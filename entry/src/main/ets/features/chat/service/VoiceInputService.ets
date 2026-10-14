import { localized } from '../../../shared/i18n/Localization';
import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { speechRecognizer } from '@kit.CoreSpeechKit';
import { VoiceInputLevelMonitor } from './VoiceInputLevelMonitor';

/**
 * Foreground, user-initiated voice input using the system's offline Chinese model.
 * onText delivers the final utterance once; onPreview replaces the current transcript.
 * Terminal statuses are finished, cancelled, and error:<reason>.
 * API configuration: https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/speechrecognizer-guide
 */
export class VoiceInputService {
  private context: common.UIAbilityContext;
  private engine: speechRecognizer.SpeechRecognitionEngine | undefined = undefined;
  private generation: number = 0;
  private sessionId: string = '';
  private phase: string = 'idle';
  private finalParts: string[] = [];
  private textCallback: ((text: string) => void) | undefined = undefined;
  private previewCallback: ((text: string) => void) | undefined = undefined;
  private statusCallback: ((status: string) => void) | undefined = undefined;
  private finishPromise: Promise<void> | undefined = undefined;
  private finishResolve: (() => void) | undefined = undefined;
  private finishReject: ((error: Error) => void) | undefined = undefined;
  private timeoutId: number = -1;
  private permissionDenied: boolean = false;
  private levelMonitor: VoiceInputLevelMonitor = new VoiceInputLevelMonitor();
  private levelCallback: ((amplitude: number | undefined) => void) | undefined = undefined;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  requiresPermissionSettings(): boolean { return this.permissionDenied; }

  /** Settings authorization is requested only after the user explicitly chooses Authorize. */
  async start(onText: (text: string) => void, onStatus: (status: string) => void,
    requestSettings: boolean = false, onPreview?: (text: string) => void,
    onLevel?: (amplitude: number | undefined) => void): Promise<void> {
    if (this.phase !== 'idle') {
      throw new Error(localized($r('app.string.chat_voice_input_is_active_finish_or_cancel_it_first')));
    }
    if (!canIUse('SystemCapability.AI.SpeechRecognizer')) {
      throw new Error(localized($r('app.string.chat_system_speech_recognition_is_unavailable_on_this_device_use_the_k')));
    }
    const token = ++this.generation;
    this.phase = 'preparing';
    this.sessionId = `nervlet-voice-${Date.now()}-${token}`;
    this.finalParts = [];
    this.permissionDenied = false;
    this.textCallback = onText;
    this.previewCallback = onPreview;
    this.levelCallback = onLevel;
    this.statusCallback = onStatus;
    this.emitStatus('requesting-permission');

    try {
      const manager = abilityAccessCtrl.createAtManager();
      const permission = await manager.requestPermissionsFromUser(this.context, ['ohos.permission.MICROPHONE']);
      if (!this.isCurrent(token)) {
        return;
      }
      let grants = permission.authResults;
      if (grants.length !== 1 || grants[0] !== abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
        this.permissionDenied = true;
        if (requestSettings) {
          this.emitStatus('opening-permission');
          grants = await manager.requestPermissionOnSetting(this.context, ['ohos.permission.MICROPHONE']);
          if (!this.isCurrent(token)) return;
        }
        if (grants.length !== 1 || grants[0] !== abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
          throw new Error(this.codeMessage(201));
        }
      }
      this.permissionDenied = false;
      this.emitStatus('preparing');
      const params: speechRecognizer.CreateEngineParams = {
        language: 'zh-CN',
        // CreateEngineParams.online is an enum-like number: 0 = online, 1 = offline.
        online: 1,
        extraParams: { 'locate': 'CN', 'recognizerMode': 'short' }
      };
      const engine = await speechRecognizer.createEngine(params);
      if (!this.isCurrent(token)) {
        // A permission dialog or engine creation may finish after the page has gone away.
        this.shutdownEngine(engine);
        return;
      }
      this.engine = engine;
      engine.setListener(this.listener(token));
      const listening: speechRecognizer.StartParams = {
        sessionId: this.sessionId,
        audioInfo: { audioType: 'pcm', sampleRate: 16000, soundChannel: 1, sampleBit: 16 },
        // Recognition mode 0 uses the engine's microphone capture, without an audio file.
        extraParams: {
          'recognitionMode': 0,
          'vadBegin': 2000,
          'vadEnd': 3000,
          'maxAudioDuration': 60000
        }
      };
      this.phase = 'starting';
      this.armTimeout(token, 70000, localized($r('app.string.chat_voice_input_timed_out_try_again')));
      engine.startListening(listening);
    } catch (error) {
      if (!this.isCurrent(token)) {
        return;
      }
      if ((error as BusinessError).code === 201) this.permissionDenied = true;
      const message = this.errorMessage(error as BusinessError);
      this.fail(token, message);
      throw new Error(message);
    }
  }

  /** Stop capture and wait for a final result before releasing the engine. */
  async finish(): Promise<void> {
    if (this.phase === 'idle') {
      return;
    }
    if (this.phase === 'preparing' || this.phase === 'starting' || !this.engine) {
      throw new Error(localized($r('app.string.chat_voice_input_is_not_ready_wait_or_cancel')));
    }
    if (!this.finishPromise) {
      this.finishPromise = new Promise<void>((resolve, reject) => {
        this.finishResolve = resolve;
        this.finishReject = reject;
      });
    }
    const completion = this.finishPromise;
    if (this.phase !== 'finishing') {
      this.phase = 'finishing';
      this.levelMonitor.stop();
      const token = this.generation;
      this.emitStatus('recognizing');
      this.armTimeout(token, 8000, localized($r('app.string.chat_timed_out_waiting_for_recognition_try_again')));
      try {
        this.engine.finish(this.sessionId);
      } catch (error) {
        this.fail(token, this.errorMessage(error as BusinessError));
      }
    }
    return completion;
  }

  /** Suppress all pending callbacks before stopping capture. Safe during permission/creation. */
  async cancel(): Promise<void> {
    if (this.phase === 'idle') {
      return;
    }
    const status = this.statusCallback;
    const resolve = this.finishResolve;
    this.release(true);
    if (status) {
      status('cancelled');
    }
    if (resolve) {
      resolve();
    }
  }

  private listener(token: number): speechRecognizer.RecognitionListener {
    return {
      onStart: (sessionId: string, _eventMessage: string): void => {
        if (this.accepts(token, sessionId) && this.phase === 'starting') {
          this.phase = 'listening';
          this.emitStatus('listening');
          if (this.levelCallback) this.levelMonitor.start((amplitude: number | undefined): void => {
            if (this.accepts(token, sessionId) && this.phase === 'listening') this.levelCallback?.(amplitude);
          });
        }
      },
      onEvent: (sessionId: string, eventCode: number, _eventMessage: string): void => {
        if (this.accepts(token, sessionId) && eventCode === 3 && this.phase !== 'finishing') {
          // SDK event 3 means audio ended, not recognition completed. Keep the engine
          // and callbacks alive until final results/onComplete, with a bounded wait.
          this.phase = 'finishing';
          this.levelMonitor.stop();
          this.emitStatus('recognizing');
          this.armTimeout(token, 8000, localized($r('app.string.chat_timed_out_waiting_for_recognition_try_again')));
        }
      },
      onResult: (sessionId: string, result: speechRecognizer.SpeechRecognitionResult): void => {
        if (!this.accepts(token, sessionId)) {
          return;
        }
        const text = result.result.trim();
        if (result.isFinal && text.length > 0) {
          this.finalParts.push(text);
        }
        // Interim results replace the current sentence; completed sentences remain before it.
        this.previewCallback?.(this.finalParts.join('') + (result.isFinal ? '' : text));
        if (result.isFinal && result.isLast) {
          this.complete(token);
        }
      },
      onComplete: (sessionId: string, _eventMessage: string): void => {
        if (this.accepts(token, sessionId)) {
          this.complete(token);
        }
      },
      onError: (sessionId: string, errorCode: number, _errorMessage: string): void => {
        if (this.accepts(token, sessionId)) {
          if (errorCode === 201) this.permissionDenied = true;
          this.fail(token, this.codeMessage(errorCode));
        }
      }
    };
  }

  private isCurrent(token: number): boolean {
    return token === this.generation && this.phase !== 'idle';
  }

  private accepts(token: number, sessionId: string): boolean {
    return this.isCurrent(token) && this.sessionId === sessionId;
  }

  private emitStatus(status: string): void {
    if (this.statusCallback) {
      this.statusCallback(status);
    }
  }

  private armTimeout(token: number, duration: number, message: string): void {
    if (this.timeoutId !== -1) {
      clearTimeout(this.timeoutId);
    }
    this.timeoutId = setTimeout((): void => {
      this.timeoutId = -1;
      this.fail(token, message);
    }, duration);
  }

  private complete(token: number): void {
    if (!this.isCurrent(token)) {
      return;
    }
    const text = this.finalParts.join('');
    const onText = this.textCallback;
    const onStatus = this.statusCallback;
    const resolve = this.finishResolve;
    this.release(false);
    if (text.length > 0 && onText) {
      onText(text);
    }
    if (onStatus) {
      onStatus('finished');
    }
    if (resolve) {
      resolve();
    }
  }

  private fail(token: number, message: string): void {
    if (!this.isCurrent(token)) {
      return;
    }
    const onStatus = this.statusCallback;
    const reject = this.finishReject;
    this.release(true);
    if (onStatus) {
      onStatus('error:' + message);
    }
    if (reject) {
      reject(new Error(message));
    }
  }

  private release(cancelListening: boolean): void {
    const engine = this.engine;
    const sessionId = this.sessionId;
    // Invalidate first: cancel/shutdown can themselves trigger listener callbacks.
    this.generation += 1;
    this.levelMonitor.stop();
    this.engine = undefined;
    this.phase = 'idle';
    this.sessionId = '';
    this.finalParts = [];
    this.textCallback = undefined;
    this.previewCallback = undefined;
    this.levelCallback = undefined;
    this.statusCallback = undefined;
    this.finishPromise = undefined;
    this.finishResolve = undefined;
    this.finishReject = undefined;
    if (this.timeoutId !== -1) {
      clearTimeout(this.timeoutId);
      this.timeoutId = -1;
    }
    if (engine) {
      if (cancelListening) {
        try {
          engine.cancel(sessionId);
        } catch (_) {
          // Shutdown must still run if the recognizer has already stopped.
        }
      }
      this.shutdownEngine(engine);
    }
  }

  private shutdownEngine(engine: speechRecognizer.SpeechRecognitionEngine): void {
    try {
      engine.shutdown();
    } catch (_) {
      // The system may already have destroyed an interrupted speech engine.
    }
  }

  private errorMessage(error: BusinessError): string {
    if (typeof error.code === 'number') {
      return this.codeMessage(error.code);
    }
    return error.message || localized($r('app.string.chat_could_not_start_voice_input_try_again_later'));
  }

  private codeMessage(code: number): string {
    if (code === 201) {
      return localized($r('app.string.chat_microphone_access_is_required_tap_authorize_to_allow_agentgo_to_u'));
    }
    if (this.permissionDenied && code >= 12100000 && code < 12200000) {
      return localized($r('app.string.chat_could_not_open_microphone_permissions_tap_authorize_again_or_allo'));
    }
    if (code === 801 || code === 1002200001) {
      return localized($r('app.string.chat_offline_speech_recognition_is_unavailable_use_the_keyboard_instea'));
    }
    if (code === 1002200006) {
      return localized($r('app.string.chat_system_speech_recognition_is_busy_try_again_later'));
    }
    if (code === 1002200003) {
      return localized($r('app.string.chat_the_recording_limit_was_reached_record_in_shorter_sections'));
    }
    return localized($r('app.string.chat_speech_recognition_is_unavailable_try_again_1_s'), code);
  }
}
