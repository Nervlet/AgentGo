import { localized } from '../../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { VoiceInputService } from './VoiceInputService';
import { appendVoiceLevel, emptyVoiceLevels } from '../model/VoiceInputWaveform';

export interface VoiceInputState {
  taskId: string;
  busy: boolean;
  status: string;
  seconds: number;
  permissionRequired: boolean;
  levels: number[];
  levelAvailable: boolean;
}

export function emptyVoiceInputState(): VoiceInputState {
  return { taskId: '', busy: false, status: '', seconds: 0, permissionRequired: false,
    levels: emptyVoiceLevels(), levelAvailable: false };
}

/** The page owns capture so composer remounts and fold changes cannot restart it. */
export class VoiceInputController {
  private voice: VoiceInputService;
  private state: VoiceInputState = emptyVoiceInputState();
  private generation: number = 0;
  private timer: number = -1;
  private baseDraft: string = '';
  private lastDraft: string = '';
  private readDraft: (taskId: string) => string | undefined;
  private writeDraft: (taskId: string, text: string) => void;
  private onState: (state: VoiceInputState) => void;

  constructor(context: common.UIAbilityContext, readDraft: (taskId: string) => string | undefined,
    writeDraft: (taskId: string, text: string) => void, onState: (state: VoiceInputState) => void) {
    this.voice = new VoiceInputService(context);
    this.readDraft = readDraft; this.writeDraft = writeDraft; this.onState = onState;
  }

  async start(taskId: string, requestSettings: boolean = false): Promise<void> {
    if (this.state.busy) return;
    const draft = this.readDraft(taskId);
    if (draft === undefined) return;
    this.cancel();
    const generation = ++this.generation;
    this.baseDraft = draft; this.lastDraft = draft;
    this.state = { taskId, busy: true, status: 'preparing', seconds: 0, permissionRequired: false,
      levels: emptyVoiceLevels(), levelAvailable: false };
    this.onState(this.state);
    try {
      await this.voice.start((text: string) => this.applyTranscript(generation, text), (status: string) => {
        if (generation !== this.generation) return;
        if (status === 'finished' || status === 'cancelled') { this.clearTimer(); this.state = emptyVoiceInputState(); this.onState(this.state); return; }
        const failed = status.startsWith('error:');
        if (status !== 'listening') this.clearTimer();
        this.publish(failed ? status.slice('error:'.length) : status, !failed, this.voice.requiresPermissionSettings());
        if (status === 'listening' && this.timer === -1) {
          this.timer = setInterval((): void => {
            if (generation === this.generation) this.publish(this.state.status, this.state.busy, false, this.state.seconds + 1);
          }, 1000);
        }
      }, requestSettings, (text: string) => this.applyTranscript(generation, text), (amplitude: number | undefined) => {
        if (generation !== this.generation || !this.state.busy || this.state.status !== 'listening') return;
        this.state = { taskId: this.state.taskId, busy: true, status: this.state.status, seconds: this.state.seconds,
          permissionRequired: false, levels: amplitude === undefined ? emptyVoiceLevels() : appendVoiceLevel(this.state.levels, amplitude),
          levelAvailable: amplitude !== undefined };
        this.onState(this.state);
      });
    } catch (error) {
      if (generation !== this.generation) return;
      this.clearTimer();
      this.publish((error as Error).message || localized($r('app.string.chat_voice_input_is_unavailable_try_again')), false, this.voice.requiresPermissionSettings());
    }
  }

  async finish(): Promise<void> {
    if (!this.state.busy || this.state.status !== 'listening') return;
    const generation = this.generation;
    try { await this.voice.finish(); } catch (error) {
      if (generation === this.generation) {
        this.clearTimer(); this.publish((error as Error).message || localized($r('app.string.chat_recognition_failed_try_again')), false, this.voice.requiresPermissionSettings());
      }
    }
  }

  /** Explicit cancel restores the original draft; navigation/interruption keeps visible words. */
  cancel(restoreDraft: boolean = false): void {
    const taskId = this.state.taskId;
    const restore = restoreDraft && this.state.busy && taskId !== '' && this.readDraft(taskId) === this.lastDraft;
    const original = this.baseDraft;
    this.generation += 1; this.clearTimer();
    this.voice.cancel().catch(() => {});
    this.state = emptyVoiceInputState(); this.onState(this.state);
    if (restore) this.writeDraft(taskId, original);
  }

  private applyTranscript(generation: number, text: string): void {
    if (generation !== this.generation || !this.state.busy) return;
    // Never replace a newer edit from another source, or text in another selected session.
    if (this.readDraft(this.state.taskId) !== this.lastDraft) { this.cancel(); return; }
    const next = text ? this.baseDraft + (this.baseDraft && !this.baseDraft.endsWith('\n') ? '\n' : '') + text : this.baseDraft;
    if (next === this.lastDraft) return;
    this.lastDraft = next; this.writeDraft(this.state.taskId, next);
  }

  private publish(status: string, busy: boolean, permissionRequired: boolean, seconds: number = this.state.seconds): void {
    this.state = { taskId: this.state.taskId, busy, status, seconds, permissionRequired,
      levels: status === 'listening' ? this.state.levels : emptyVoiceLevels(),
      levelAvailable: status === 'listening' && this.state.levelAvailable };
    this.onState(this.state);
  }

  private clearTimer(): void { if (this.timer !== -1) clearInterval(this.timer); this.timer = -1; }
}
