import { localized } from '../../shared/i18n/Localization';
import { util } from '@kit.ArkTS';
import { HostProfile } from './HostProfile';
import { SshExecResult } from './SshExecChannel';
import { SshConnectionState } from './SshConnectionState';

export interface SshCommandChannel {
  ready: Promise<void>;
  done: Promise<SshExecResult>;
  open(host: HostProfile, command: string): Promise<void>;
  send(text: string): Promise<void>;
  close(): void;
  trust(): Promise<void>;
  authenticate(kind: string, secret: string, passphrase: string): void;
  selectCredential(id: string, kind: string): void;
  useSaved(unlock: boolean): Promise<void>;
}
export type SshCommandChannelFactory = (state: (value: SshConnectionState) => void,
  data: (value: string) => void) => SshCommandChannel;
export interface SshCommandRunner { run(command: string): Promise<SshExecResult>; }
interface PendingCommand {
  resolve: (value: SshExecResult) => void;
  reject: (error: Error) => void;
  timer: number;
}

// One shell per host. Base64 frames preserve newlines/NULs without parsing ls or terminal output.
// The final NUL-delimited status belongs to the wrapper, not to command output.
export const SSH_COMMAND_SERVER: string = [
  'exec sh -c ' + "'" +
  'while IFS=" " read -r request payload; do',
  '  case "$request" in ""|*[!0-9]*) exit 2;; esac',
  '  printf "%s " "$request"',
  '  { printf "%s" "$payload" | base64 -d | sh 2>&1; code=$?; printf "\\000%d\\000" "$code"; } | base64 | tr -d "\\r\\n"',
  '  printf "\\n"',
  'done' + "'"
].join('\n');

export class SshCommandSession implements SshCommandRunner {
  private host: HostProfile;
  private factory: SshCommandChannelFactory;
  private channel?: SshCommandChannel;
  private opening?: Promise<void>;
  private epoch: number = 0;
  private serial: number = 0;
  private cancellation: number = 0;
  private queue: Promise<void> = Promise.resolve();
  private pending: Map<number, PendingCommand> = new Map();
  private buffer: string = '';
  private listeners: Set<(state: SshConnectionState) => void> = new Set();
  private base64: util.Base64Helper = new util.Base64Helper();
  private encoder: util.TextEncoder = new util.TextEncoder();
  private decoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
  state: SshConnectionState = { phase: 'idle', message: localized($r('app.string.workspace_not_connected')), fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };

  constructor(host: HostProfile, factory: SshCommandChannelFactory) { this.host = host; this.factory = factory; }
  subscribe(listener: (state: SshConnectionState) => void): () => void {
    this.listeners.add(listener); listener(this.state); return () => this.listeners.delete(listener);
  }
  private publish(state: SshConnectionState): void { this.state = state; this.listeners.forEach(listener => listener(state)); }
  private async connect(): Promise<void> {
    if (this.opening) return this.opening;
    if (this.channel && this.state.phase === 'ready') return;
    const epoch = ++this.epoch;
    this.buffer = '';
    const channel = this.factory((state: SshConnectionState) => {
      if (epoch !== this.epoch) return;
      this.publish(state);
      if (state.phase === 'error' || state.phase === 'closed') this.invalidate(state.message || localized($r('app.string.workspace_remote_data_connection_disconnected')));
    }, (data: string) => { if (epoch === this.epoch) this.receive(data); });
    this.channel = channel;
    const opening = (async (): Promise<void> => {
      await channel.open(this.host, SSH_COMMAND_SERVER);
      channel.done.then(() => { if (epoch === this.epoch) this.invalidate(localized($r('app.string.workspace_remote_data_connection_disconnected'))); },
        (error: Error) => { if (epoch === this.epoch) this.invalidate(error.message); });
      await channel.ready;
      if (epoch !== this.epoch) throw new Error(localized($r('app.string.workspace_remote_data_connection_cancelled')));
    })();
    this.opening = opening;
    try { await opening; }
    catch (error) { if (epoch === this.epoch) this.invalidate((error as Error).message); throw error as Error; }
    finally { if (this.opening === opening) this.opening = undefined; }
  }
  run(command: string): Promise<SshExecResult> {
    const cancellation = this.cancellation;
    const operation = this.queue.then(async (): Promise<SshExecResult> => {
      // A queued read must not reopen a connection after an explicit cancel/background.
      if (cancellation !== this.cancellation) throw new Error(localized($r('app.string.workspace_remote_read_cancelled_try_again')));
      await this.connect();
      const channel = this.channel;
      if (!channel) throw new Error(localized($r('app.string.workspace_remote_data_connection_unavailable')));
      const id = ++this.serial;
      return new Promise<SshExecResult>((resolve, reject) => {
        const timer = setTimeout(() => this.invalidate(localized($r('app.string.workspace_remote_read_timed_out_try_again'))), 30000);
        this.pending.set(id, { resolve, reject, timer });
        channel.send(id + ' ' + this.base64.encodeToStringSync(this.encoder.encodeInto(command)) + '\n')
          .catch((error: Error) => { if (this.channel === channel) this.invalidate(error.message); });
      });
    });
    this.queue = operation.then(() => {}, () => {});
    return operation;
  }
  private receive(data: string): void {
    this.buffer += data;
    if (this.buffer.length > 2 * 1024 * 1024) { this.invalidate(localized($r('app.string.workspace_results_are_too_large_narrow_the_scope'))); return; }
    let newline = this.buffer.indexOf('\n');
    while (newline >= 0) {
      const line = this.buffer.slice(0, newline).trim(); this.buffer = this.buffer.slice(newline + 1);
      const separator = line.indexOf(' ');
      const id = Number(line.slice(0, separator));
      const pending = separator > 0 ? this.pending.get(id) : undefined;
      if (pending) {
        try {
          const decoded = this.decoder.decodeToString(this.base64.decodeSync(line.slice(separator + 1)));
          const statusAt = decoded.lastIndexOf('\0', decoded.length - 2);
          const status = decoded.slice(statusAt + 1, -1);
          if (!decoded.endsWith('\0') || statusAt < 0 || !/^\d+$/.test(status)) throw new Error(localized($r('app.string.workspace_incomplete_remote_response')));
          const output = decoded.slice(0, statusAt);
          const exitCode = Number(status);
          clearTimeout(pending.timer); this.pending.delete(id);
          pending.resolve({ stdout: exitCode === 0 ? output : '', stderr: exitCode === 0 ? '' : output, exitCode });
        } catch (_) { this.invalidate(localized($r('app.string.workspace_invalid_remote_data_format_reload'))); return; }
      }
      newline = this.buffer.indexOf('\n');
    }
  }
  private invalidate(message: string): void {
    const channel = this.channel; this.channel = undefined; this.opening = undefined; this.epoch += 1; this.cancellation += 1; this.buffer = '';
    this.pending.forEach((request: PendingCommand) => { clearTimeout(request.timer); request.reject(new Error(message)); });
    this.pending.clear();
    this.publish({ phase: 'error', message, fingerprint: this.state.fingerprint,
      previousFingerprint: this.state.previousFingerprint, keyType: this.state.keyType, generation: this.epoch, requiresInteraction: false });
    channel?.close();
  }
  close(): void { this.invalidate(localized($r('app.string.workspace_remote_data_connection_paused'))); }
  trust(): Promise<void> { return this.channel?.trust() ?? Promise.resolve(); }
  authenticate(kind: string, secret: string, passphrase: string): void { this.channel?.authenticate(kind, secret, passphrase); }
  selectCredential(id: string, kind: string): void { this.channel?.selectCredential(id, kind); }
  useSaved(): Promise<void> { return this.channel?.useSaved(true) ?? Promise.resolve(); }
}
