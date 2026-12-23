import { localized } from '../../shared/i18n/Localization';
import { SshTextWriter } from './SshTextWriter';
import { util } from '@kit.ArkTS';
import { HostProfile } from './HostProfile';
import { CredentialSecret, SavedCredentialProvider, CredentialReadInterruptedError } from '../credentials/Credential';
import { HostTrustStore } from './SshTransport';
import { SshDataTransport, SshDataSnapshot } from './SshDataTransport';
import { SshConnectionState } from './SshConnectionState';
export interface SshExecResult { stdout: string; stderr: string; exitCode: number; }
export type DataStateListener = (state: SshConnectionState) => void;
/** One independently authenticated SSH exec or upload channel. */
export class SshExecChannel implements SshTextWriter {
  private transport: SshDataTransport;
  private trustStore: HostTrustStore;
  private credentials: SavedCredentialProvider;
  private listener: DataStateListener;
  private onData: (stdout: string) => void;
  private onBytes?: (bytes: Uint8Array) => Promise<void>;
  private receiving: boolean = false;
  private downloading: boolean = false;
  private textFile: boolean = false;
  private outputWork: Promise<void> = Promise.resolve();
  private handle: number = 0;
  private opened: boolean = false;
  private inputEnding: boolean = false;
  private inputFinish?: Promise<void>;
  private completed?: SshExecResult;
  private authRequest: number = 0;
  private timer: number = -1;
  private epoch: number = 0;
  private host?: HostProfile;
  private trusted: boolean = false;
  private known: string = '';
  private endpoint: string = '';
  private credentialId: string = '';
  private credentialKind: string = '';
  private attempted: boolean = false;
  private initialPassword: string = '';
  private manualAuthentication: boolean = false;
  private busy: boolean = false;
  private lastPhase: string = '';
  private lastMessage: string = '';
  private stdout: string = '';
  private stderr: string = '';
  private stdoutDecoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
  private stderrDecoder: util.TextDecoder = util.TextDecoder.create('utf-8', { ignoreBOM: true });
  private base64: util.Base64Helper = new util.Base64Helper();
  private writes: Promise<void> = Promise.resolve();
  private readyResolve?: () => void;
  private readyReject?: (error: Error) => void;
  private doneResolve?: (value: SshExecResult) => void;
  private doneReject?: (error: Error) => void;
  private closed: boolean = false;
  state: SshConnectionState = { phase: 'idle', message: localized($r('app.string.workspace_not_connected')), fingerprint: '', previousFingerprint: '', keyType: '', generation: 0, requiresInteraction: false };
  bytesTransferred: number = 0;
  totalBytes: number = -1;
  ready: Promise<void> = Promise.resolve();
  done: Promise<SshExecResult> = Promise.resolve<SshExecResult>({ stdout: '', stderr: '', exitCode: -1 });

  constructor(transport: SshDataTransport, trustStore: HostTrustStore, credentials: SavedCredentialProvider,
    listener: DataStateListener, onData: (stdout: string) => void = (): void => {},
    onBytes?: (bytes: Uint8Array) => Promise<void>) {
    this.transport = transport; this.trustStore = trustStore; this.credentials = credentials;
    this.listener = listener; this.onData = onData; this.onBytes = onBytes;
  }
  setInitialPassword(password: string): void { if (!this.opened && !this.closed) this.initialPassword = password; }
  openTextFile(host: HostProfile, directory: string): Promise<void> {
    this.textFile = true;
    return this.open(host, directory);
  }
  openDownload(host: HostProfile, path: string): Promise<void> {
    if (!this.onBytes) return Promise.reject(new Error(localized($r('app.string.workspace_missing_download_file_receiver'))));
    this.downloading = true;
    return this.open(host, path);
  }
  async open(host: HostProfile, command: string, uploadPath: string = '', resumeOffset: number = 0): Promise<void> {
    if (!Number.isSafeInteger(resumeOffset) || resumeOffset < 0 || (!uploadPath && resumeOffset !== 0)) throw new Error(localized($r('app.string.workspace_invalid_resume_offset')));
    if (this.opened || this.closed) throw new Error(localized($r('app.string.workspace_data_channels_cannot_be_reused')));
    this.opened = true;
    if (host.removed) throw new Error(localized($r('app.string.workspace_select_an_available_ssh_connection')));
    this.host = host; this.epoch += 1;
    this.endpoint = '[' + host.hostname.trim().toLowerCase() + ']:' + host.port;
    const direct = host.localEnvironment === 'hishell';
    this.credentialId = direct ? '' : host.credentialId ?? ''; this.credentialKind = direct ? '' : host.authentication;
    this.ready = new Promise<void>((resolve, reject) => { this.readyResolve = resolve; this.readyReject = reject; });
    this.done = new Promise<SshExecResult>((resolve, reject) => { this.doneResolve = resolve; this.doneReject = reject; });
    // Consumers may wait for authentication before awaiting completion.
    this.ready.catch(() => {}); this.done.catch(() => {});
    this.publish('connecting', localized($r('app.string.workspace_connecting_to_the_remote_workspace')));
    try {
      if (direct) {
        this.initialPassword = '';
        if (!this.transport.createHiShell || host.hostname !== '127.0.0.1') throw new Error(localized($r('app.string.settings_hishell_service_hint')));
        const mode = this.textFile ? 'edit' : this.downloading ? 'download' : uploadPath ? 'upload' : 'exec';
        const handle = await this.transport.createHiShell(mode, uploadPath || command, resumeOffset);
        if (this.closed) { if (handle) this.transport.close(handle); return; }
        if (!handle) throw new Error(localized($r('app.string.workspace_native_hishell_channel_error')));
        this.handle = handle;
        this.timer = setInterval(() => this.tick(), 30);
        return;
      }
      this.known = await this.trustStore.get(this.endpoint);
      if (this.closed) return;
      this.handle = this.textFile ? (this.transport.createTextFile?.(host.hostname.trim(), host.port, command) ?? 0) : this.downloading ? (this.transport.createDownload?.(host.hostname.trim(), host.port, command) ?? 0) : uploadPath ? this.transport.createUpload(host.hostname.trim(), host.port, uploadPath, 384, resumeOffset) :
        this.transport.createExec(host.hostname.trim(), host.port, command);
      if (!this.handle) throw new Error(localized($r('app.string.workspace_could_not_create_an_ssh_data_channel_close')));
      this.timer = setInterval(() => this.tick(), 30);
    } catch (error) { this.fail((error as Error).message); }
  }
  private interactionRequired(phase: string): boolean {
    if (phase === 'verify') return !this.trusted;
    // The first auth snapshot arrives before useSaved starts. A configured, untried
    // credential is already automatic work, so it must not briefly open an auth page.
    if (phase === 'auth') return !this.busy && (!this.trusted || (!this.credentialId && !this.initialPassword) || this.attempted);
    return phase === 'authenticating' && this.manualAuthentication;
  }
  private publish(phase: string, message: string, fingerprint: string = this.state.fingerprint,
    keyType: string = this.state.keyType, requiresInteraction: boolean = this.interactionRequired(phase), nativeMessage?: string): void {
    this.state = { phase, message, nativeMessage, fingerprint, keyType, previousFingerprint: this.known, generation: this.epoch,
      hostId: this.host?.id, credentialId: this.credentialId, credentialKind: this.credentialKind, credentialBusy: this.busy,
      requiresInteraction };
    this.listener(this.state);
  }
  /** Cancellation callers await the current sink before closing its file descriptor. */
  drainOutput(): Promise<void> { return this.outputWork; }
  private tick(): void {
    if (!this.handle || this.closed || this.receiving) return;
    try {
      const result: SshDataSnapshot = this.transport.pollData(this.handle);
      if (Number.isSafeInteger(result.bytesTransferred) && result.bytesTransferred >= this.bytesTransferred)
        this.bytesTransferred = result.bytesTransferred;
      if (result.totalBytes !== undefined && Number.isSafeInteger(result.totalBytes) && result.totalBytes >= 0)
        this.totalBytes = result.totalBytes;
      if (this.onBytes && result.stdoutBase64) {
        const bytes = this.base64.decodeSync(result.stdoutBase64);
        this.receiving = true;
        this.outputWork = (async (): Promise<void> => {
          await this.onBytes!(bytes);
          if (!this.closed) this.consume(result);
        })().catch((): void => { this.fail(localized($r('app.string.workspace_local_file_write_failed_check_available_storage_and'))); })
          .finally((): void => { this.receiving = false; });
        return;
      }
      this.consume(result);
    } catch (_) { this.fail(localized($r('app.string.workspace_could_not_read_ssh_data_reconnect'))); }
  }
  private consume(result: SshDataSnapshot): void {
      if (result.phase === 'verify' && !this.trusted && this.known.length > 0 && this.known === result.fingerprint)
        this.trusted = this.transport.trust(this.handle, result.fingerprint);
      if (result.stdoutBase64 && !this.onBytes) {
        const text = this.stdoutDecoder.decodeToString(this.base64.decodeSync(result.stdoutBase64), { stream: true });
        // Command captures are bounded. Protocol mode consumes immediately.
        this.stdout = (this.stdout + text).slice(-1024 * 1024); this.onData(text);
      }
      if (result.stderrBase64)
        this.stderr = (this.stderr + this.stderrDecoder.decodeToString(this.base64.decodeSync(result.stderrBase64), { stream: true })).slice(-32768);
      if (result.phase !== this.state.phase || result.phase !== this.lastPhase || result.message !== this.lastMessage) {
        this.lastPhase = result.phase; this.lastMessage = result.message;
        this.publish(result.phase, result.message, result.fingerprint, result.keyType, this.interactionRequired(result.phase), result.nativeMessage);
      }
      if (result.phase === 'auth' && !this.attempted && !this.busy) {
        if (this.initialPassword && this.trusted) {
          const password = this.initialPassword; this.initialPassword = '';
          this.submitAuthentication('password', password, '');
        } else if (this.credentialId && !this.initialPassword) this.useSaved(true);
      }
      if (result.phase === 'ready') { this.readyResolve?.(); this.readyResolve = undefined; this.readyReject = undefined; }
      if (result.phase === 'error') { this.fail(result.message || localized($r('app.string.workspace_ssh_data_channel_error'))); return; }
      if (result.phase === 'closed') {
        const tail = this.stdoutDecoder.decodeToString(new Uint8Array(0)); this.stdout += tail; if (tail) this.onData(tail);
        this.stderr += this.stderrDecoder.decodeToString(new Uint8Array(0));
        const value: SshExecResult = { stdout: this.stdout, stderr: this.stderr, exitCode: result.exitCode };
        // A short exec may exit between polls without an observable ready snapshot.
        this.completed = value; this.readyResolve?.();
        this.readyResolve = undefined; this.readyReject = undefined;
        this.finish(); this.doneResolve?.(value);
        this.doneResolve = undefined; this.doneReject = undefined;
      }
  }
  async trust(): Promise<void> {
    if (!this.handle || this.state.phase !== 'verify') return;
    const handle = this.handle; const fingerprint = this.state.fingerprint;
    try {
      await this.trustStore.put(this.endpoint, fingerprint);
      if (handle !== this.handle || this.closed) return;
      this.trusted = this.transport.trust(handle, fingerprint);
      if (this.trusted) { this.known = fingerprint; this.publish('verify', localized($r('app.string.workspace_host_fingerprint_confirmed'))); }
      else this.publish('verify', localized($r('app.string.workspace_host_fingerprint_confirmation_not_submitted_try_again')));
    } catch (_) { this.publish('verify', localized($r('app.string.workspace_could_not_save_host_fingerprint_try_again'))); }
  }
  selectCredential(id: string, kind: string): void {
    if (this.busy || this.state.phase !== 'auth' || !id || (kind !== 'password' && kind !== 'privateKey')) return;
    this.authRequest += 1; this.credentialId = id; this.credentialKind = kind; this.attempted = true;
    this.publish('auth', localized($r('app.string.workspace_using_selected_credentials')), this.state.fingerprint, this.state.keyType, false);
    this.useSaved(true);
  }
  authenticate(kind: string, secret: string, passphrase: string): boolean {
    this.authRequest += 1; this.manualAuthentication = true;
    return this.submitAuthentication(kind, secret, passphrase);
  }
  private submitAuthentication(kind: string, secret: string, passphrase: string): boolean {
    this.attempted = true;
    if (!this.host || !this.handle || !this.trusted || this.state.phase !== 'auth') return false;
    if (this.transport.authenticate(this.handle, this.host.username, kind, secret, passphrase)) {
      this.publish('authenticating', localized($r('app.string.workspace_verifying_ssh_identity')));
      return true;
    }
    this.publish('auth', localized($r('app.string.workspace_authentication_not_submitted_try_again')), this.state.fingerprint, this.state.keyType, true);
    return false;
  }
  async useSaved(unlock: boolean = true): Promise<void> {
    if (!this.handle || !this.trusted || this.state.phase !== 'auth' || this.busy || !this.credentialId) return;
    this.attempted = true; this.busy = true; const handle = this.handle; const request = ++this.authRequest;
    this.publish('auth', localized($r('app.string.workspace_reading_ssh_credentials')));
    let value: CredentialSecret | undefined;
    try {
      value = await this.credentials.read(this.credentialId, this.credentialKind, unlock, !!this.host?.localEnvironment);
      if (handle !== this.handle || this.closed || request !== this.authRequest) return;
      this.submitAuthentication(value.kind, value.secret, value.passphrase);
    } catch (error) {
      if (handle === this.handle && !this.closed && request === this.authRequest) {
        if (error instanceof CredentialReadInterruptedError) this.fail(error.message);
        else this.publish('auth', (error as Error).message, this.state.fingerprint, this.state.keyType, true);
      }
    } finally {
      if (value) { value.secret = ''; value.passphrase = ''; }
      this.busy = false;
      if (!this.closed) this.publish(this.state.phase, this.state.message);
    }
  }
  // HarmonyOS TextEncoder.encodeInto('') returns undefined instead of an empty array.
  send(text: string): Promise<void> { return this.sendBytes(text.length ? new util.TextEncoder().encodeInto(text) : new Uint8Array(0)); }
  sendBytes(bytes: Uint8Array, startOffset: number = 0): Promise<void> {
    if (!Number.isSafeInteger(startOffset) || startOffset < 0 || startOffset > bytes.length)
      return Promise.reject(new Error(localized($r('app.string.workspace_invalid_resume_offset'))));
    if (this.inputEnding || this.closed) return Promise.reject(new Error(localized($r('app.string.workspace_ssh_input_ended'))));
    const pending = bytes.slice(startOffset);
    const operation = this.writes.then(async (): Promise<void> => {
      await this.ready;
      let offset = 0; let blockedAt = Date.now();
      while (offset < pending.length) {
        if (this.closed || !this.handle) throw new Error(localized($r('app.string.workspace_ssh_data_channel_disconnected')));
        const end = Math.min(pending.length, offset + 32768);
        const chunk = pending.slice(offset, end);
        if (this.transport.writeBytes(this.handle, chunk.buffer as ArrayBuffer)) { offset = end; blockedAt = Date.now(); }
        else {
          if (Date.now() - blockedAt > 30000) throw new Error(localized($r('app.string.workspace_remote_write_timed_out')));
          await new Promise<void>((resolve) => setTimeout(resolve, 20));
        }
      }
    });
    // Keep the failed write in the chain: EOF must never turn a truncated upload into success.
    this.writes = operation;
    operation.then(() => { pending.fill(0); }, (error: Error) => { pending.fill(0); this.fail(error.message); });
    return operation;
  }
  finishInput(): Promise<void> {
    if (this.inputFinish) return this.inputFinish;
    this.inputEnding = true;
    const operation = this.writes.then(async (): Promise<void> => {
      await this.ready;
      if (this.completed) return;
      if (!this.handle || this.closed || !this.transport.finishInput(this.handle)) throw new Error(localized($r('app.string.workspace_could_not_finish_remote_input')));
    });
    this.inputFinish = operation; this.writes = operation;
    operation.catch((error: Error) => this.fail(error.message));
    return operation;
  }
  private finish(): void {
    this.closed = true; this.initialPassword = ''; this.authRequest += 1; this.busy = false; if (this.timer !== -1) clearInterval(this.timer); this.timer = -1;
    if (this.handle) this.transport.close(this.handle); this.handle = 0;
  }
  private fail(message: string): void {
    if (this.closed) return;
    this.publish('error', message, this.state.fingerprint, this.state.keyType, false, message === this.state.message ? this.state.nativeMessage : undefined); this.finish();
    this.readyReject?.(new Error(message)); this.doneReject?.(new Error(message));
    this.readyReject = undefined; this.doneReject = undefined;
  }
  close(): void { this.fail(localized($r('app.string.workspace_disconnected_remote_tasks_can_resume_after_reconnecting'))); }
}
