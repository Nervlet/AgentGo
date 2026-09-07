import { HostProfile } from '../../model/HostProfile';
import { SshTransport, SshSnapshot, HostTrustStore } from './SshTransport';
import { SavedCredentialProvider, CredentialSecret } from '../../model/Credential';
export interface TerminalState {
  phase: string; message: string; fingerprint: string; previousFingerprint: string; keyType: string; generation: number;
}
export type TerminalListener = (state: TerminalState, output: string) => void;
class ManagedTerminal {
  handle: number = 0;
  epoch: number = 0;
  endpoint: string = '';
  username: string = '';
  credentialId: string = '';
  credentialKind: string = '';
  credentialAttempted: boolean = false;
  credentialBusy: boolean = false;
  credentialError: string = '';
  authRequest: number = 0;
  knownFingerprint: string = '';
  trusted: boolean = false;
  columns: number = 80;
  rows: number = 24;
  history: string[] = [];
  historySize: number = 0;
  state: TerminalState = { phase: 'idle', message: '尚未连接', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  listeners: Set<TerminalListener> = new Set<TerminalListener>();
}
/** Owns live terminals; views subscribe without owning their network lifetimes. */
export class SshSessionManager {
  private transport: SshTransport;
  private trustStore: HostTrustStore;
  private credentials?: SavedCredentialProvider;
  private terminals: Map<string, ManagedTerminal> = new Map<string, ManagedTerminal>();
  private timer: number = -1;
  constructor(transport: SshTransport, trustStore: HostTrustStore, credentials?: SavedCredentialProvider) {
    this.transport = transport; this.trustStore = trustStore; this.credentials = credentials;
  }
  private terminal(id: string): ManagedTerminal {
    let terminal = this.terminals.get(id);
    if (!terminal) { terminal = new ManagedTerminal(); this.terminals.set(id, terminal); }
    return terminal;
  }
  state(id: string): TerminalState { return this.terminal(id).state; }
  history(id: string): string[] { return this.terminal(id).history.slice(); }
  subscribe(id: string, listener: TerminalListener): void { this.terminal(id).listeners.add(listener); }
  unsubscribe(id: string, listener: TerminalListener): void { this.terminals.get(id)?.listeners.delete(listener); }
  private publish(terminal: ManagedTerminal, phase: string, message: string, fingerprint: string = '', keyType: string = '', output: string = ''): void {
    terminal.state = { phase, message, fingerprint, previousFingerprint: terminal.knownFingerprint,
      keyType, generation: terminal.epoch };
    terminal.listeners.forEach((listener: TerminalListener) => listener(terminal.state, output));
  }
  async connect(id: string, host: HostProfile, directory: string): Promise<void> {
    const terminal = this.terminal(id);
    if (terminal.handle) this.transport.close(terminal.handle);
    terminal.handle = 0; terminal.epoch += 1; const epoch = terminal.epoch;
    terminal.trusted = false; terminal.knownFingerprint = ''; terminal.username = host.username;
    terminal.credentialId = host.credentialId ?? ''; terminal.credentialKind = host.authentication;
    terminal.credentialAttempted = false; terminal.credentialBusy = false; terminal.credentialError = '';
    terminal.authRequest += 1;
    terminal.endpoint = '[' + host.hostname.trim().toLowerCase() + ']:' + host.port;
    terminal.history = []; terminal.historySize = 0;
    this.publish(terminal, 'connecting', '正在建立 SSH 连接');
    try {
      const known = await this.trustStore.get(terminal.endpoint);
      if (terminal.epoch !== epoch || this.terminals.get(id) !== terminal) return;
      terminal.knownFingerprint = known;
      terminal.handle = this.transport.create(host.hostname.trim(), host.port, directory);
      if (!terminal.handle) throw new Error('无法创建 SSH 会话，最多同时打开 16 个连接');
      this.transport.resize(terminal.handle, terminal.columns, terminal.rows);
      if (this.timer === -1) this.timer = setInterval(() => this.tick(), 40);
    } catch (error) { if (terminal.epoch === epoch) this.publish(terminal, 'error', (error as Error).message); }
  }
  tick(): void {
    this.terminals.forEach((terminal: ManagedTerminal, id: string) => {
      if (!terminal.handle) return;
      try {
        const snapshot: SshSnapshot = this.transport.poll(terminal.handle);
        if (snapshot.phase === 'verify' && !terminal.trusted && terminal.knownFingerprint === snapshot.fingerprint) {
          terminal.trusted = this.transport.trust(terminal.handle, snapshot.fingerprint);
        }
        if (snapshot.output) {
          terminal.history.push(snapshot.output); terminal.historySize += snapshot.output.length;
          while (terminal.historySize > 1400000 && terminal.history.length > 1) terminal.historySize -= terminal.history.shift()!.length;
        }
        const message = snapshot.phase === 'auth' && terminal.credentialError ? terminal.credentialError : snapshot.message;
        if (snapshot.phase !== terminal.state.phase || message !== terminal.state.message || snapshot.output ||
          snapshot.fingerprint !== terminal.state.fingerprint) {
          this.publish(terminal, snapshot.phase, message, snapshot.fingerprint, snapshot.keyType, snapshot.output);
        }
        if (snapshot.phase === 'auth' && terminal.credentialId && !terminal.credentialAttempted && this.credentials) this.useSaved(id, false);
        if (snapshot.phase === 'closed' || snapshot.phase === 'error') {
          this.transport.close(terminal.handle); terminal.handle = 0;
        }
      } catch (_) {
        this.transport.close(terminal.handle); terminal.handle = 0;
        this.publish(terminal, 'error', 'SSH 通道异常，请重新连接');
      }
    });
    let running: boolean = false;
    this.terminals.forEach((terminal: ManagedTerminal) => { if (terminal.handle) running = true; });
    if (!running && this.timer !== -1) {
      clearInterval(this.timer); this.timer = -1;
    }
  }
  async trust(id: string): Promise<void> {
    const terminal = this.terminal(id); const epoch = terminal.epoch; const handle = terminal.handle;
    if (!handle || terminal.state.phase !== 'verify') return;
    const fingerprint = terminal.state.fingerprint;
    try {
      await this.trustStore.put(terminal.endpoint, fingerprint);
      if (terminal.epoch !== epoch || terminal.handle !== handle) return;
      terminal.trusted = this.transport.trust(handle, fingerprint);
      if (terminal.trusted) terminal.knownFingerprint = fingerprint;
    } catch (_) {
      if (terminal.epoch === epoch && terminal.handle === handle)
        this.publish(terminal, 'verify', '指纹未能保存，请重试', fingerprint, terminal.state.keyType);
    }
  }
  authenticate(id: string, kind: string, secret: string, passphrase: string): boolean {
    const terminal = this.terminal(id);
    terminal.credentialAttempted = true; terminal.credentialError = '';
    terminal.authRequest += 1;
    return terminal.handle !== 0 && terminal.trusted && terminal.state.phase === 'auth' &&
      this.transport.authenticate(terminal.handle, terminal.username, kind, secret, passphrase);
  }
  async useSaved(id: string, unlock: boolean): Promise<void> {
    const terminal = this.terminal(id); const epoch = terminal.epoch; const handle = terminal.handle;
    if (!this.credentials || !terminal.credentialId || terminal.credentialBusy || !terminal.trusted || terminal.state.phase !== 'auth') return;
    terminal.credentialAttempted = true; terminal.credentialBusy = true; terminal.credentialError = '';
    const request = ++terminal.authRequest;
    let value: CredentialSecret | undefined;
    try {
      value = await this.credentials.read(terminal.credentialId, terminal.credentialKind, unlock);
      if (terminal.epoch !== epoch || terminal.handle !== handle || terminal.authRequest !== request || this.terminals.get(id) !== terminal) return;
      if (!this.authenticate(id, value.kind, value.secret, value.passphrase)) terminal.credentialError = '认证状态已变化，请重新连接';
    } catch (error) {
      if (terminal.epoch === epoch && terminal.handle === handle && terminal.authRequest === request) terminal.credentialError = (error as Error).message;
    } finally {
      if (value) { value.secret = ''; value.passphrase = ''; }
      if (terminal.epoch === epoch) terminal.credentialBusy = false;
    }
  }
  write(id: string, data: string): boolean {
    const terminal = this.terminal(id);
    return terminal.handle !== 0 && terminal.state.phase === 'ready' && this.transport.write(terminal.handle, data);
  }
  resize(id: string, columns: number, rows: number): void {
    const terminal = this.terminal(id); terminal.columns = columns; terminal.rows = rows;
    if (terminal.handle) this.transport.resize(terminal.handle, columns, rows);
  }
  disconnect(id: string): void {
    const terminal = this.terminals.get(id); if (!terminal) return;
    terminal.epoch += 1;
    if (terminal.handle) this.transport.close(terminal.handle);
    terminal.handle = 0; terminal.trusted = false;
    this.publish(terminal, 'closed', '已断开', terminal.state.fingerprint, terminal.state.keyType);
  }
  close(id: string): void { this.disconnect(id); this.terminals.delete(id); }
  dispose(): void {
    this.terminals.forEach((_terminal: ManagedTerminal, id: string) => this.close(id));
    if (this.timer !== -1) clearInterval(this.timer); this.timer = -1;
  }
}
