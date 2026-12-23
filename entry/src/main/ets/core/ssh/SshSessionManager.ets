import { localized } from '../../shared/i18n/Localization';
import { HostProfile, LocalHostEnvironment } from './HostProfile';
import { SshTransport, SshSnapshot, HostTrustStore } from './SshTransport';
import { SavedCredentialProvider, CredentialSecret } from '../credentials/Credential';
import { SshConnectionState } from './SshConnectionState';
export type TerminalListener = (state: SshConnectionState, output: string) => void;
class ManagedTerminal {
  hostId: string = '';
  localEnvironment?: LocalHostEnvironment;
  handle: number = 0;
  epoch: number = 0;
  endpoint: string = '';
  directory: string = '';
  viewVisible: boolean = false;
  username: string = '';
  credentialId: string = '';
  credentialKind: string = '';
  credentialAttempted: boolean = false;
  credentialBusy: boolean = false;
  credentialError: string = '';
  initialPassword: string = '';
  authRequest: number = 0;
  knownFingerprint: string = '';
  trusted: boolean = false;
  columns: number = 80;
  rows: number = 24;
  history: string[] = [];
  historySize: number = 0;
  state: SshConnectionState = { phase: 'idle', message: localized($r('app.string.workspace_not_connected')), fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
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
  // Read-only queries must not revive a terminal after its last view has closed.
  state(id: string): SshConnectionState {
    return this.terminals.get(id)?.state ?? { phase: 'idle', message: localized($r('app.string.workspace_not_connected')), fingerprint: '',
      previousFingerprint: '', keyType: '', generation: 0 };
  }
  hasSession(id: string): boolean { return this.terminals.has(id); }
  history(id: string): string[] { return this.terminals.get(id)?.history.slice() ?? []; }
  subscribe(id: string, listener: TerminalListener): void { this.terminal(id).listeners.add(listener); }
  unsubscribe(id: string, listener: TerminalListener): void { this.terminals.get(id)?.listeners.delete(listener); }
  private publish(terminal: ManagedTerminal, phase: string, message: string, fingerprint: string = '', keyType: string = '', output: string = '', nativeMessage?: string): void {
    terminal.state = { phase, message, nativeMessage, fingerprint, previousFingerprint: terminal.knownFingerprint,
      keyType, generation: terminal.epoch, hostId: terminal.hostId, credentialId: terminal.credentialId,
      credentialKind: terminal.credentialKind, credentialBusy: terminal.credentialBusy };
    if (phase === 'verify' && terminal.trusted && fingerprint && terminal.knownFingerprint === fingerprint) {
      terminal.state.requiresInteraction = false;
    }
    terminal.listeners.forEach((listener: TerminalListener) => listener(terminal.state, output));
  }
  /** View restoration only starts an unused terminal. Cancelled or failed connections require an explicit retry. */
  ensureConnected(id: string, host: HostProfile, directory: string): Promise<void> {
    const terminal = this.terminals.get(id);
    if (terminal?.state.phase === 'idle') {
      terminal.hostId = host.id; terminal.directory = directory; terminal.username = host.username;
      terminal.endpoint = '[' + host.hostname.trim().toLowerCase() + ']:' + host.port;
    }
    if (host.removed || (host.localEnvironment !== 'hishell' && !host.credentialId) ||
      (host.authentication !== 'password' && host.authentication !== 'privateKey') || this.state(id).phase !== 'idle')
      return Promise.resolve();
    return this.connect(id, host, directory);
  }
  setViewVisible(id: string, visible: boolean): void {
    const terminal = this.terminals.get(id); if (terminal) terminal.viewVisible = visible;
  }
  /** A deliberate connection-settings save may resume waiting authentication without replacing a live SSH session. */
  savedHostUpdated(host: HostProfile): void {
    if (host.removed || !host.credentialId ||
      (host.authentication !== 'password' && host.authentication !== 'privateKey')) return;
    const endpoint = '[' + host.hostname.trim().toLowerCase() + ']:' + host.port;
    this.terminals.forEach((terminal: ManagedTerminal, id: string) => {
      if (terminal.hostId !== host.id || terminal.endpoint !== endpoint || terminal.username !== host.username) return;
      if (terminal.state.phase === 'idle' && terminal.viewVisible) this.ensureConnected(id, host, terminal.directory);
      else if (terminal.state.phase === 'auth' && !terminal.credentialBusy)
        this.selectCredential(id, host.credentialId!, host.authentication);
    });
  }
  async connect(id: string, host: HostProfile, directory: string, initialPassword: string = ''): Promise<void> {
    const terminal = this.terminal(id);
    if (terminal.handle) this.transport.close(terminal.handle);
    terminal.handle = 0; terminal.epoch += 1; const epoch = terminal.epoch;
    terminal.hostId = host.id; terminal.directory = directory; terminal.localEnvironment = host.localEnvironment;
    terminal.initialPassword = !host.removed && host.authentication === 'password' ? initialPassword : '';
    initialPassword = '';
    if (host.removed) {
      terminal.trusted = false; terminal.credentialId = ''; terminal.credentialBusy = false;
      this.publish(terminal, 'removed', localized($r('app.string.workspace_connection_removed_history_is_preserved_create_a_new'))); return;
    }
    terminal.trusted = false; terminal.knownFingerprint = ''; terminal.username = host.username;
    const direct = host.localEnvironment === 'hishell';
    terminal.credentialId = direct ? '' : host.credentialId ?? ''; terminal.credentialKind = direct ? '' : host.authentication;
    terminal.credentialAttempted = false; terminal.credentialBusy = false; terminal.credentialError = '';
    terminal.authRequest += 1;
    terminal.endpoint = '[' + host.hostname.trim().toLowerCase() + ']:' + host.port;
    terminal.history = []; terminal.historySize = 0;
    this.publish(terminal, 'connecting', localized(direct ? $r('app.string.workspace_native_hishell_connecting') :
      $r('app.string.workspace_establishing_ssh_connection')));
    try {
      if (direct) {
        terminal.initialPassword = '';
        if (!this.transport.createHiShell || host.hostname !== '127.0.0.1') throw new Error(localized($r('app.string.settings_hishell_service_hint')));
        const handle = await this.transport.createHiShell('terminal', directory, 0);
        if (terminal.epoch !== epoch || this.terminals.get(id) !== terminal) {
          if (handle) this.transport.close(handle);
          return;
        }
        if (!handle) throw new Error(localized($r('app.string.workspace_native_hishell_channel_error')));
        terminal.handle = handle;
      } else {
        const known = await this.trustStore.get(terminal.endpoint);
        if (terminal.epoch !== epoch || this.terminals.get(id) !== terminal) return;
        terminal.knownFingerprint = known;
        terminal.handle = this.transport.create(host.hostname.trim(), host.port, directory);
      }
      if (!terminal.handle) throw new Error(localized($r('app.string.workspace_could_not_create_an_ssh_session_up_to')));
      this.transport.resize(terminal.handle, terminal.columns, terminal.rows);
      if (this.timer === -1) this.timer = setInterval(() => this.tick(), 40);
    } catch (error) {
      if (terminal.epoch === epoch) { terminal.initialPassword = ''; this.publish(terminal, 'error', (error as Error).message); }
    }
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
          this.publish(terminal, snapshot.phase, message, snapshot.fingerprint, snapshot.keyType, snapshot.output, message === snapshot.message ? snapshot.nativeMessage : undefined);
        }
        if (snapshot.phase === 'auth' && !terminal.credentialAttempted) {
          if (terminal.initialPassword && terminal.trusted) {
            const password = terminal.initialPassword; terminal.initialPassword = '';
            this.authenticate(id, 'password', password, '');
          } else if (terminal.credentialId && !terminal.initialPassword && this.credentials) this.useSaved(id, true);
        }
        if (snapshot.phase === 'closed' || snapshot.phase === 'error') {
          terminal.initialPassword = ''; this.transport.close(terminal.handle); terminal.handle = 0;
        }
      } catch (_) {
        terminal.initialPassword = ''; this.transport.close(terminal.handle); terminal.handle = 0;
        this.publish(terminal, 'error', localized($r('app.string.workspace_ssh_channel_error_reconnect')));
      }
    });
    let running: boolean = false;
    this.terminals.forEach((terminal: ManagedTerminal) => { if (terminal.handle) running = true; });
    if (!running && this.timer !== -1) {
      clearInterval(this.timer); this.timer = -1;
    }
  }
  async trust(id: string): Promise<void> {
    const terminal = this.terminals.get(id); if (!terminal) return;
    const epoch = terminal.epoch; const handle = terminal.handle;
    if (!handle || terminal.state.phase !== 'verify') return;
    const fingerprint = terminal.state.fingerprint;
    try {
      await this.trustStore.put(terminal.endpoint, fingerprint);
      if (terminal.epoch !== epoch || terminal.handle !== handle) return;
      terminal.trusted = this.transport.trust(handle, fingerprint);
      if (terminal.trusted) terminal.knownFingerprint = fingerprint;
    } catch (_) {
      if (terminal.epoch === epoch && terminal.handle === handle)
        this.publish(terminal, 'verify', localized($r('app.string.workspace_could_not_save_fingerprint_try_again')), fingerprint, terminal.state.keyType);
    }
  }
  authenticate(id: string, kind: string, secret: string, passphrase: string): boolean {
    const terminal = this.terminals.get(id);
    if (!terminal || terminal.localEnvironment === 'hishell') return false;
    terminal.credentialAttempted = true; terminal.credentialError = '';
    terminal.authRequest += 1;
    const submitted = terminal.handle !== 0 && terminal.trusted && terminal.state.phase === 'auth' &&
      this.transport.authenticate(terminal.handle, terminal.username, kind, secret, passphrase);
    if (submitted) this.publish(terminal, 'authenticating', localized($r('app.string.workspace_verifying_ssh_identity')), terminal.state.fingerprint, terminal.state.keyType);
    return submitted;
  }
  selectCredential(id: string, credentialId: string, kind: string): boolean {
    const terminal = this.terminals.get(id);
    if (!terminal || terminal.state.phase !== 'auth' || terminal.credentialBusy ||
      !credentialId || (kind !== 'password' && kind !== 'privateKey') || terminal.localEnvironment === 'hishell') return false;
    terminal.authRequest += 1; terminal.credentialId = credentialId; terminal.credentialKind = kind;
    terminal.credentialAttempted = true; terminal.credentialError = '';
    this.publish(terminal, 'auth', localized($r('app.string.workspace_using_selected_credentials')), terminal.state.fingerprint, terminal.state.keyType);
    this.useSaved(id, true);
    return true;
  }
  async useSaved(id: string, unlock: boolean): Promise<void> {
    const terminal = this.terminals.get(id); if (!terminal) return;
    const epoch = terminal.epoch; const handle = terminal.handle;
    if (!this.credentials || !terminal.credentialId || terminal.credentialBusy || !terminal.trusted || terminal.state.phase !== 'auth') return;
    terminal.credentialAttempted = true; terminal.credentialBusy = true; terminal.credentialError = '';
    this.publish(terminal, 'auth', localized($r('app.string.workspace_reading_selected_credentials')), terminal.state.fingerprint, terminal.state.keyType);
    const request = ++terminal.authRequest;
    let value: CredentialSecret | undefined;
    try {
      value = await this.credentials.read(terminal.credentialId, terminal.credentialKind, unlock, !!terminal.localEnvironment);
      if (terminal.epoch !== epoch || terminal.handle !== handle || terminal.authRequest !== request || this.terminals.get(id) !== terminal) return;
      if (!this.authenticate(id, value.kind, value.secret, value.passphrase)) terminal.credentialError = localized($r('app.string.workspace_authentication_state_changed_reconnect'));
    } catch (error) {
      if (terminal.epoch === epoch && terminal.handle === handle && terminal.authRequest === request) terminal.credentialError = (error as Error).message;
    } finally {
      if (value) { value.secret = ''; value.passphrase = ''; }
      if (terminal.epoch === epoch && this.terminals.get(id) === terminal) {
        terminal.credentialBusy = false;
        this.publish(terminal, terminal.state.phase, terminal.credentialError || terminal.state.message,
          terminal.state.fingerprint, terminal.state.keyType);
      }
    }
  }
  write(id: string, data: string): boolean {
    const terminal = this.terminals.get(id); if (!terminal) return false;
    return terminal.handle !== 0 && terminal.state.phase === 'ready' && this.transport.write(terminal.handle, data);
  }
  resize(id: string, columns: number, rows: number): void {
    const terminal = this.terminals.get(id); if (!terminal) return;
    terminal.columns = columns; terminal.rows = rows;
    if (terminal.handle) this.transport.resize(terminal.handle, columns, rows);
  }
  disconnect(id: string): void {
    const terminal = this.terminals.get(id); if (!terminal) return;
    terminal.epoch += 1;
    if (terminal.handle) this.transport.close(terminal.handle);
    terminal.handle = 0; terminal.trusted = false; terminal.initialPassword = ''; terminal.credentialBusy = false;
    this.publish(terminal, 'closed', localized($r('app.string.workspace_disconnected')), terminal.state.fingerprint, terminal.state.keyType);
  }
  close(id: string): void { this.disconnect(id); this.terminals.delete(id); }
  dispose(): void {
    this.terminals.forEach((_terminal: ManagedTerminal, id: string) => this.close(id));
    if (this.timer !== -1) clearInterval(this.timer); this.timer = -1;
  }
}
