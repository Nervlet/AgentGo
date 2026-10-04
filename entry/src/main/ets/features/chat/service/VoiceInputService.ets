import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { speechRecognizer } from '@kit.CoreSpeechKit';
import { VoiceInputLevelMonitor } from './VoiceInputLevelMonitor';

/**
 * Foreground, user-initiated voice input using the system's offline Chinese model.
 * onText delivers the final utterance once; onPreview replaces the current transcript.
 * Terminal statuses are 结束, 已取消, and 识别失败：<reason>.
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

  /** Settings authorization is requested only after the user explicitly chooses 去授权. */
  async start(onText: (text: string) => void, onStatus: (status: string) => void,
    requestSettings: boolean = false, onPreview?: (text: string) => void,
    onLevel?: (amplitude: number | undefined) => void): Promise<void> {
    if (this.phase !== 'idle') {
      throw new Error('语音输入正在进行，请先完成或取消。');
    }
    if (!canIUse('SystemCapability.AI.SpeechRecognizer')) {
      throw new Error('当前设备不支持系统语音识别，请使用键盘输入。');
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
    this.emitStatus('正在请求麦克风权限');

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
          this.emitStatus('正在打开麦克风授权');
          grants = await manager.requestPermissionOnSetting(this.context, ['ohos.permission.MICROPHONE']);
          if (!this.isCurrent(token)) return;
        }
        if (grants.length !== 1 || grants[0] !== abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
          throw new Error(this.codeMessage(201));
        }
      }
      this.permissionDenied = false;
      this.emitStatus('正在准备');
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
      this.armTimeout(token, 70000, '语音输入超时，请重试。');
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
      throw new Error('语音输入尚未就绪，请稍等或取消。');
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
      this.emitStatus('正在识别');
      this.armTimeout(token, 8000, '识别结果等待超时，请重试。');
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
      status('已取消');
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
          this.emitStatus('正在聆听');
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
          this.emitStatus('正在识别');
          this.armTimeout(token, 8000, '识别结果等待超时，请重试。');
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
      onStatus('结束');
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
      onStatus(`识别失败：${message}`);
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
    return error.message || '无法启动语音输入，请稍后重试。';
  }

  private codeMessage(code: number): string {
    if (code === 201) {
      return '未获得麦克风权限，请点击“去授权”允许 AgentGo 使用麦克风。';
    }
    if (this.permissionDenied && code >= 12100000 && code < 12200000) {
      return '麦克风授权窗口暂时无法打开，请再次点击“去授权”，或在系统设置中允许 AgentGo 使用麦克风。';
    }
    if (code === 801 || code === 1002200001) {
      return '当前设备的离线语音识别不可用，请使用键盘输入。';
    }
    if (code === 1002200006) {
      return '系统语音识别正被占用，请稍后重试。';
    }
    if (code === 1002200003) {
      return '语音时长已达到上限，请分段输入。';
    }
    return `语音识别暂时不可用，请重试（${code}）。`;
  }
}
