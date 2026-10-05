import { HostProfile } from '../ssh/HostProfile';
import { SshConnectionState } from '../ssh/SshConnectionState';

export type ForwardDirection = 'local' | 'remote';
export interface PortForwardRule {
  id: string; name: string; hostId: string; direction: ForwardDirection;
  bindAddress: string; listenPort: number; targetHost: string; targetPort: number;
}
export interface PortForwardView { rule: PortForwardRule; state: SshConnectionState; }
export interface PortForwardStorage { load(): PortForwardRule[]; save(rules: PortForwardRule[]): void; }
export interface PortForwardConnection {
  open(host: HostProfile, command: string): Promise<void>;
  close(): void;
  trust(): Promise<void>;
  authenticate(kind: string, secret: string, passphrase: string): void;
  selectCredential(id: string, kind: string): void;
  useSaved(unlock: boolean): Promise<void>;
}
export type PortForwardFactory = (rule: PortForwardRule, listener: (state: SshConnectionState) => void) => PortForwardConnection;
function copyState(state: SshConnectionState): SshConnectionState {
  return { phase: state.phase, message: state.message, fingerprint: state.fingerprint, previousFingerprint: state.previousFingerprint,
    keyType: state.keyType, generation: state.generation, hostId: state.hostId, credentialId: state.credentialId,
    credentialKind: state.credentialKind, credentialBusy: state.credentialBusy, requiresInteraction: state.requiresInteraction };
}
function stoppedState(message: string = '未启动'): SshConnectionState {
  return { phase: 'idle', message, fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
}
export function validateForwardRule(rule: PortForwardRule): PortForwardRule {
  if (!rule || typeof rule.id !== 'string' || !rule.id || rule.id.length > 100 ||
    typeof rule.hostId !== 'string' || !rule.hostId || rule.hostId.length > 100) throw new Error('请选择 SSH 机器');
  if (typeof rule.name !== 'string' || !rule.name.trim() || rule.name.length > 80 || /[\0\r\n]/.test(rule.name)) throw new Error('名称请输入 1–80 个字符');
  if (rule.direction !== 'local' && rule.direction !== 'remote') throw new Error('请选择映射方向');
  if (rule.bindAddress !== '127.0.0.1' && rule.bindAddress !== '0.0.0.0') throw new Error('监听地址无效');
  if (!Number.isInteger(rule.listenPort) || rule.listenPort < 1 || rule.listenPort > 65535 ||
    !Number.isInteger(rule.targetPort) || rule.targetPort < 1 || rule.targetPort > 65535) throw new Error('端口请输入 1–65535 之间的整数');
  if (typeof rule.targetHost !== 'string' || !rule.targetHost.trim() || rule.targetHost.length > 253 ||
    /[\s/\0]/.test(rule.targetHost.trim())) throw new Error('目标地址请输入主机名或 IP，不含协议和路径');
  return { id: rule.id, name: rule.name.trim(), hostId: rule.hostId, direction: rule.direction, bindAddress: rule.bindAddress,
    listenPort: rule.listenPort, targetHost: rule.targetHost.trim(), targetPort: rule.targetPort };
}
export function forwardActive(state: SshConnectionState): boolean {
  return ['connecting', 'verify', 'auth', 'authenticating', 'ready'].includes(state.phase);
}
const AUTO_RETRY_DELAYS_MS: number[] = [2000, 4000, 8000, 15000];
/** Owns rules and connection lifetimes independently of any settings page or terminal. */
export class PortForwarding {
  private rules: PortForwardRule[] = [];
  private states: Map<string, SshConnectionState> = new Map();
  private connections: Map<string, PortForwardConnection> = new Map();
  private hosts: HostProfile[] = [];
  private listeners: Set<() => void> = new Set();
  private storage: PortForwardStorage;
  private factory: PortForwardFactory;
  private requireAccess: () => void;
  private enabled: Set<string> = new Set();
  private foregroundActive: boolean = true;
  private retryTimers: Map<string, number> = new Map();
  private retryAttempts: Map<string, number> = new Map();
  loadError: string = '';
  constructor(storage: PortForwardStorage, factory: PortForwardFactory, requireAccess: () => void = (): void => {}) {
    this.storage = storage; this.factory = factory; this.requireAccess = requireAccess;
    try {
      const rules = storage.load();
      if (!Array.isArray(rules) || rules.length > 100) throw new Error('端口映射配置格式无效');
      const parsed = rules.map((rule: PortForwardRule) => validateForwardRule(rule));
      if (new Set(parsed.map((rule: PortForwardRule) => rule.id)).size !== parsed.length) throw new Error('端口映射 ID 重复');
      this.rules = parsed;
    } catch (error) { this.loadError = (error as Error).message + '，原配置已保留'; }
  }
  subscribe(listener: () => void): () => void { this.listeners.add(listener); return (): void => { this.listeners.delete(listener); }; }
  private publish(): void { this.listeners.forEach((listener: () => void) => listener()); }
  list(): PortForwardView[] { return this.rules.map((rule: PortForwardRule): PortForwardView => ({ rule: validateForwardRule(rule), state: copyState(this.states.get(rule.id) ?? stoppedState()) })); }
  setHosts(hosts: HostProfile[]): void {
    this.rules.forEach((rule: PortForwardRule): void => {
      const previous = this.hosts.find((host: HostProfile) => host.id === rule.hostId);
      const next = hosts.find((host: HostProfile) => host.id === rule.hostId && !host.removed);
      if (!next || (previous && (previous.hostname !== next.hostname || previous.port !== next.port || previous.username !== next.username)))
        this.stop(rule.id, next ? '机器连接信息已变化，请重新启动' : 'SSH 机器已移除');
    });
    this.hosts = hosts.map((host: HostProfile): HostProfile => ({ id: host.id, name: host.name, hostname: host.hostname, port: host.port, username: host.username,
      authentication: host.authentication, credentialId: host.credentialId, removed: host.removed }));
    if (this.foregroundActive) this.resume();
  }
  save(value: PortForwardRule): void {
    if (this.loadError) throw new Error(this.loadError);
    const rule = validateForwardRule(value);
    if (!this.hosts.some((host: HostProfile) => host.id === rule.hostId && !host.removed)) throw new Error('SSH 机器不可用');
    if (this.connections.has(rule.id)) throw new Error('请先停止映射，再修改规则');
    if (!this.rules.some((item: PortForwardRule) => item.id === rule.id) && this.rules.length >= 100) throw new Error('最多保存 100 条映射');
    const next = this.rules.filter((item: PortForwardRule) => item.id !== rule.id).concat([rule]);
    this.storage.save(next); this.rules = next; this.states.delete(rule.id); this.publish();
  }
  remove(id: string): void {
    if (this.loadError) throw new Error(this.loadError);
    const next = this.rules.filter((rule: PortForwardRule) => rule.id !== id);
    this.storage.save(next); this.stop(id); this.rules = next; this.states.delete(id); this.publish();
  }
  /** Background drops keep the intent; returning to the foreground resumes rules that were running. */
  foreground(active: boolean): void {
    this.foregroundActive = active;
    if (active) this.resume();
    else this.clearRetries();
  }
  private resume(): void {
    if (!this.foregroundActive) return;
    Array.from(this.enabled).forEach((id: string): void => {
      if (this.connections.has(id)) return;
      const rule = this.rules.find((item: PortForwardRule) => item.id === id);
      if (!rule) { this.enabled.delete(id); return; }
      if (!this.hosts.some((host: HostProfile) => host.id === rule.hostId && !host.removed)) return;
      const current = this.states.get(id);
      if (current && current.requiresInteraction) return;
      this.start(id).catch((): void => {});
    });
  }
  private clearRetryTimer(id: string): void {
    const timer = this.retryTimers.get(id);
    if (timer !== undefined) clearTimeout(timer);
    this.retryTimers.delete(id);
  }
  private resetRetry(id: string): void {
    this.clearRetryTimer(id); this.retryAttempts.delete(id);
  }
  private clearRetries(): void {
    this.retryTimers.forEach((timer: number): void => clearTimeout(timer));
    this.retryTimers.clear(); this.retryAttempts.clear();
  }
  /** A bounded retry while the app is in the foreground, so a network blip does not need a manual start. */
  private scheduleRetry(id: string): void {
    if (!this.foregroundActive || !this.enabled.has(id) || this.retryTimers.has(id)) return;
    const attempt = (this.retryAttempts.get(id) ?? 0) + 1;
    if (attempt > AUTO_RETRY_DELAYS_MS.length) return;
    this.retryAttempts.set(id, attempt);
    const timer = setTimeout((): void => {
      this.retryTimers.delete(id);
      if (!this.foregroundActive || !this.enabled.has(id) || this.connections.has(id)) return;
      this.attempt(id).catch((): void => {});
    }, AUTO_RETRY_DELAYS_MS[attempt - 1]);
    this.retryTimers.set(id, timer);
  }
  /** A user or foreground start gets a fresh retry budget; the automatic retries keep counting. */
  async start(id: string): Promise<void> {
    this.retryAttempts.delete(id);
    return this.attempt(id);
  }
  private async attempt(id: string): Promise<void> {
    if (this.connections.has(id)) return;
    this.requireAccess();
    const rule = this.rules.find((item: PortForwardRule) => item.id === id);
    if (!rule) throw new Error('映射不存在');
    const host = this.hosts.find((item: HostProfile) => item.id === rule.hostId && !item.removed);
    if (!host) throw new Error('SSH 机器不可用');
    const conflict = this.rules.some((other: PortForwardRule): boolean => other.id !== id && this.connections.has(other.id) &&
      other.direction === rule.direction && other.listenPort === rule.listenPort &&
      (rule.direction === 'local' || this.hosts.some((item: HostProfile): boolean => item.id === other.hostId &&
        item.hostname.trim().toLowerCase() === host.hostname.trim().toLowerCase())));
    if (conflict) throw new Error('已有映射使用此监听端口，请先停止或更换端口');
    const connection = this.factory(rule, (state: SshConnectionState): void => {
      if (this.connections.get(id) !== connection) return;
      this.states.set(id, copyState(state));
      if (state.phase === 'ready') this.resetRetry(id);
      if (state.phase === 'error' || state.phase === 'closed') {
        this.connections.delete(id);
        if (!state.requiresInteraction) this.scheduleRetry(id);
      }
      this.publish();
    });
    this.connections.set(id, connection); const connecting = stoppedState('正在连接'); connecting.phase = 'connecting'; this.states.set(id, connecting); this.publish();
    this.enabled.add(id); this.clearRetryTimer(id);
    try { await connection.open(host, ''); }
    catch (error) {
      if (this.connections.get(id) === connection) {
        this.connections.delete(id); connection.close();
        const failed = stoppedState((error as Error).message); failed.phase = 'error'; this.states.set(id, failed); this.publish();
        if (!failed.requiresInteraction) this.scheduleRetry(id);
      }
    }
  }
  stop(id: string, message: string = '已停止'): void {
    this.enabled.delete(id); this.resetRetry(id);
    const connection = this.connections.get(id); this.connections.delete(id); connection?.close();
    if (connection || this.states.has(id)) { this.states.set(id, stoppedState(message)); this.publish(); }
  }
  connection(id: string): PortForwardConnection | undefined { return this.connections.get(id); }
  dispose(): void { this.clearRetries(); this.enabled.clear(); Array.from(this.connections.keys()).forEach((id: string) => this.stop(id)); this.listeners.clear(); }
}
