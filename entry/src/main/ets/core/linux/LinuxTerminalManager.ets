import { localized } from '../../shared/i18n/Localization';
import { util } from '@kit.ArkTS';
import native, { LinuxTerminalSnapshot } from 'libagentgo_linux.so';
import { SshConnectionState } from '../ssh/SshConnectionState';
import { TerminalListener } from '../ssh/SshSessionManager';
import { LinuxSandboxRuntime } from './LinuxSandboxRuntime';
import { terminalStartCommand, terminalResizeCommand, terminalStopCommand, terminalStatusCommand, terminalRecord } from './LinuxTerminalCommands';

class LinuxTerminal {
  state: SshConnectionState = { phase: 'idle', message: localized($r('app.string.workspace_not_started_2')), fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  listeners: Set<TerminalListener> = new Set<TerminalListener>();
  history: string[] = [];
  size: number = 0;
  slot: number = -1;
  handle: number = 0;
  token: string = '';
  columns: number = 80;
  rows: number = 24;
  resizeTimer: number = -1;
  resizePending: boolean = false;
  launch?: Promise<void>;
  stopping?: Promise<void>;
}

/** Owns guest TTYs and bounded output independently of ArkUI component mounts. */
export class LinuxTerminalManager {
  private terminals: Map<string, LinuxTerminal> = new Map();
  private slots: Set<number> = new Set<number>();
  private timer: number = -1;
  private checking: boolean = false;
  private lastCheck: number = 0;
  private get(id: string): LinuxTerminal {
    let value = this.terminals.get(id);
    if (!value) { value = new LinuxTerminal(); this.terminals.set(id, value); }
    return value;
  }
  state(id: string): SshConnectionState { return this.terminals.get(id)?.state ?? new LinuxTerminal().state; }
  history(id: string): string[] { return this.terminals.get(id)?.history.slice() ?? []; }
  hasSession(id: string): boolean { return this.terminals.has(id); }
  subscribe(id: string, listener: TerminalListener): void { this.get(id).listeners.add(listener); }
  unsubscribe(id: string, listener: TerminalListener): void { this.terminals.get(id)?.listeners.delete(listener); }
  setViewVisible(_id: string, _visible: boolean): void {}
  private publish(value: LinuxTerminal, phase: string, message: string, output: string = ''): void {
    value.state = { phase, message, generation: value.state.generation, fingerprint: '', previousFingerprint: '', keyType: '' };
    value.listeners.forEach((listener: TerminalListener): void => listener(value.state, output));
  }
  ensureConnected(id: string, directory: string): Promise<void> {
    return this.state(id).phase === 'idle' ? this.connect(id, directory) : Promise.resolve();
  }
  async connect(id: string, directory: string): Promise<void> {
    const value = this.get(id);
    if (value.launch) return;
    if (value.stopping) await value.stopping;
    if (this.terminals.get(id) !== value) return;
    if (value.handle || value.token) {
      if (value.state.phase !== 'error') return;
      this.disconnect(id); if (value.stopping) await value.stopping;
      if (value.handle || value.token || this.terminals.get(id) !== value) return;
    }
    value.state.generation++; const generation = value.state.generation;
    value.history = []; value.size = 0;
    this.publish(value, 'connecting', localized($r('app.string.workspace_preparing_local_linux')));
    const launch = this.start(id, value, generation, directory);
    value.launch = launch;
    try { await launch; }
    catch (error) { if (value.state.generation === generation) this.publish(value, 'error', (error as Error).message); }
    finally { if (value.launch === launch) value.launch = undefined; }
  }
  private async start(id: string, value: LinuxTerminal, generation: number, directory: string): Promise<void> {
    LinuxSandboxRuntime.retain('terminal-' + id, true);
    try {
      await LinuxSandboxRuntime.service().prepare();
      if (value.state.generation !== generation) return;
      const slot = [0, 1, 2, 3, 4, 5, 6, 7].find((index: number): boolean => !this.slots.has(index));
      if (slot === undefined) throw new Error(localized($r('app.string.workspace_up_to_eight_local_terminals_can_run_at')));
      this.slots.add(slot); value.slot = slot; value.token = util.generateRandomUUID(false);
      value.handle = native.terminalOpen(LinuxSandboxRuntime.vm().terminalPath(slot));
      const result = await LinuxSandboxRuntime.vm().shell(terminalStartCommand(value.token, slot, directory, value.columns, value.rows));
      if (result.exitCode !== 0) throw new Error(localized($r('app.string.workspace_local_terminal_could_not_start')));
      let accepted = false;
      for (let i = 0; i < 30 && value.state.generation === generation; i++) {
        const check = await LinuxSandboxRuntime.vm().shell('test -s ' + terminalRecord(value.token) + '/pid');
        if (check.exitCode === 0) { accepted = true; break; }
        await new Promise<void>((resolve): void => { setTimeout(resolve, 100); });
      }
      if (value.state.generation !== generation) return;
      if (!accepted) throw new Error(localized($r('app.string.workspace_local_terminal_startup_not_confirmed_close_it_and')));
      this.publish(value, 'ready', localized($r('app.string.workspace_local_linux')));
      this.resize(id, value.columns, value.rows);
      if (this.timer === -1) this.timer = setInterval((): void => this.tick(), 40);
    } catch (error) {
      await this.release(value); LinuxSandboxRuntime.retain('terminal-' + id, false); throw error as Error;
    } finally {
      if (value.state.generation !== generation) { await this.release(value); LinuxSandboxRuntime.retain('terminal-' + id, false); }
    }
  }
  private tick(): void {
    const available = LinuxSandboxRuntime.service().available();
    this.terminals.forEach((value: LinuxTerminal, id: string): void => {
      if (!value.handle || value.stopping || value.launch) return;
      if (!available) { if (value.state.phase !== 'paused') this.publish(value, 'paused', localized($r('app.string.workspace_local_linux_paused'))); return; }
      try {
        if (value.resizePending && value.resizeTimer === -1) this.resize(id, value.columns, value.rows);
        const frame: LinuxTerminalSnapshot = native.terminalPoll(value.handle);
        const bytes = new Uint8Array(frame.output);
        if (bytes.length) {
          const output = new util.Base64Helper().encodeToStringSync(bytes);
          value.history.push(output); value.size += output.length;
          while (value.size > 1400000 && value.history.length > 1) value.size -= value.history.shift()!.length;
          this.publish(value, 'ready', localized($r('app.string.workspace_local_linux')), output);
        } else if (value.state.phase === 'paused') this.publish(value, 'ready', localized($r('app.string.workspace_local_linux')));
        if (frame.closed) this.disconnect(id);
      } catch (error) { this.disconnect(id); this.publish(value, 'error', (error as Error).message); }
    });
    if (available && !this.checking && Date.now() - this.lastCheck > 2000) this.checkExited();
    if (!Array.from(this.terminals.values()).some((value: LinuxTerminal): boolean => !!value.handle) && this.timer !== -1) {
      clearInterval(this.timer); this.timer = -1;
    }
  }
  private async checkExited(): Promise<void> {
    const active = Array.from(this.terminals.values()).filter((value: LinuxTerminal): boolean => !!value.handle && !value.launch && !value.stopping);
    if (!active.length) return;
    this.checking = true; this.lastCheck = Date.now();
    try {
      const result = await LinuxSandboxRuntime.vm().shell(terminalStatusCommand(active.map((value: LinuxTerminal): string => value.token)));
      const ended = util.TextDecoder.create('utf-8').decodeToString(result.bytes).trim().split('\n');
      this.terminals.forEach((value: LinuxTerminal, id: string): void => { if (ended.includes(value.token)) this.disconnect(id); });
    } catch (_) { /* A paused VM keeps its TTYs; the next foreground poll checks them. */ }
    finally { this.checking = false; }
  }
  write(id: string, text: string): boolean {
    const value = this.terminals.get(id);
    if (!value?.handle || value.state.phase !== 'ready' || !LinuxSandboxRuntime.service().available() || !text.length) return false;
    try { return native.terminalWrite(value.handle, new util.TextEncoder().encodeInto(text).buffer as ArrayBuffer); }
    catch (_) { this.disconnect(id); return false; }
  }
  resize(id: string, columns: number, rows: number): void {
    const value = this.get(id);
    if (!Number.isInteger(columns) || columns < 2 || columns > 1000 || !Number.isInteger(rows) || rows < 1 || rows > 1000) return;
    value.columns = columns; value.rows = rows; value.resizePending = true;
    if (value.resizeTimer !== -1) clearTimeout(value.resizeTimer);
    value.resizeTimer = setTimeout((): void => {
      value.resizeTimer = -1;
      if (value.handle && !value.stopping && LinuxSandboxRuntime.service().available()) {
        value.resizePending = false;
        LinuxSandboxRuntime.vm().shell(terminalResizeCommand(value.slot, value.columns, value.rows)).catch((): void => { value.resizePending = true; });
      }
    }, 100);
  }
  private async release(value: LinuxTerminal): Promise<void> {
    if (value.resizeTimer !== -1) { clearTimeout(value.resizeTimer); value.resizeTimer = -1; }
    if (value.token) {
      // Do not reuse a console if stopping its previous shell was not confirmed.
      const result = await LinuxSandboxRuntime.vm().shell(terminalStopCommand(value.token));
      if (result.exitCode !== 0) throw new Error(localized($r('app.string.workspace_terminal_stop_not_confirmed_resume_local_linux_and')));
      value.token = '';
    }
    if (value.handle) { native.terminalClose(value.handle); value.handle = 0; }
    this.slots.delete(value.slot); value.slot = -1;
  }
  disconnect(id: string): void {
    const value = this.terminals.get(id); if (!value || value.stopping) return;
    value.state.generation++; this.publish(value, 'closing', localized($r('app.string.workspace_closing_local_terminal')));
    const stop = (async (): Promise<void> => {
      try {
        if (value.launch && (value.handle || value.token)) await value.launch;
        await this.release(value); this.publish(value, 'closed', localized($r('app.string.workspace_terminal_ended')));
        LinuxSandboxRuntime.retain('terminal-' + id, false);
      } catch (error) { this.publish(value, 'error', (error as Error).message); }
    })();
    value.stopping = stop;
    stop.finally((): void => { if (value.stopping === stop) value.stopping = undefined; });
  }
  async close(id: string): Promise<void> {
    const value = this.terminals.get(id); if (!value) return;
    this.disconnect(id); if (value.stopping) await value.stopping;
    if (value.handle || value.token) throw new Error(localized($r('app.string.workspace_the_terminal_is_still_open_enable_local_linux')));
    this.terminals.delete(id);
  }
}
