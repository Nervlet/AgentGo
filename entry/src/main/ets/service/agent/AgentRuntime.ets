import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HostProfile } from '../../model/HostProfile';
import { TaskSession } from '../../model/WorkbenchModels';
import { AgentAccountInfo, AgentAccountValidation, validAgentProvider, agentSupportsValidation } from '../../model/AgentAccount';
import { AgentEvent, AgentSnapshot, AgentModel, AgentResult, AgentParams } from '../../model/AgentProtocol';
import { applyAgentEvent } from '../../model/AgentState';
import { TerminalState } from '../ssh/SshSessionManager';
import { nativeSshDataTransport } from '../SshCore';
import { KnownHostsStore } from '../ssh/KnownHostsStore';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { AgentAccountRuntime } from './AgentAccountRuntime';
import { RemoteDataChannel } from './RemoteDataChannel';
import { RemoteBootstrap, RemoteInstallation, REMOTE_INSTALLATION_MISSING_SENTINEL, REMOTE_INSTALLATION_MISSING_EXIT_CODE } from './RemoteBootstrap';
import { RemoteInstallationCache } from './RemoteInstallationCache';
import { AgentRpcClient, AgentRemoteError } from './AgentRpcClient';
import { AgentSessionCache, PendingAgentRun } from './AgentSessionCache';
export interface AgentView {
  taskId: string; connected: boolean; busy: boolean; status: string; error: string; accountId: string;
  snapshot?: AgentSnapshot; acceptedPrompt?: string; sshState: TerminalState; tools: string[];
}
export type AgentViewListener = (view: AgentView) => void;
class RemoteInstallationMissingError extends Error {}
class ManagedAgent {
  taskId: string = '';
  target: string = '';
  automaticTarget: string = '';
  automaticFailures: number = 0;
  automaticRetryAt: number = 0;
  automaticPaused: boolean = false;
  hostId: string = '';
  sourceTask?: TaskSession;
  connectionHost?: HostProfile;
  generation: number = 0;
  sending: boolean = false;
  acceptedPrompt: string = '';
  connected: boolean = false;
  busy: boolean = false;
  status: string = '尚未连接 Agent';
  error: string = '';
  accountId: string = '';
  snapshot?: AgentSnapshot;
  sshState: TerminalState = { phase: 'idle', message: '尚未连接', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  tools: string[] = [];
  channel?: RemoteDataChannel;
  rpc?: AgentRpcClient;
  connecting?: Promise<void>;
  resuming?: Promise<void>;
  synchronizing: boolean = false;
  restoring: boolean = false;
  restorationEvents: AgentEvent[] = [];
  restorationBytes: number = 0;
  restorationError: string = '';
}
export class AgentRuntime {
  private static current?: AgentRuntime;
  private context: common.UIAbilityContext;
  private sessions: Map<string, ManagedAgent> = new Map<string, ManagedAgent>();
  private cache: AgentSessionCache;
  private installations: RemoteInstallationCache;
  private listeners: Set<AgentViewListener> = new Set<AgentViewListener>();
  private trust: KnownHostsStore;
  private constructor(context: common.UIAbilityContext) {
    this.context = context; this.cache = new AgentSessionCache(context); this.trust = new KnownHostsStore(context);
    this.installations = new RemoteInstallationCache(context);
  }
  static configure(context: common.UIAbilityContext): void {
    AgentAccountRuntime.configure(context);
    if (!AgentRuntime.current) AgentRuntime.current = new AgentRuntime(context);
  }
  static manager(): AgentRuntime {
    if (!AgentRuntime.current) throw new Error('Agent 尚未初始化'); return AgentRuntime.current;
  }
  private session(taskId: string): ManagedAgent {
    let session = this.sessions.get(taskId);
    if (!session) {
      session = new ManagedAgent(); session.taskId = taskId;
      try { session.accountId = this.cache.get(taskId).accountId; } catch (error) { session.error = (error as Error).message; }
      this.sessions.set(taskId, session);
    }
    return session;
  }
  view(taskId: string): AgentView {
    const session = this.session(taskId);
    return { taskId, connected: session.connected, busy: session.busy || session.sending, status: session.status, error: session.error,
      accountId: session.accountId, acceptedPrompt: session.acceptedPrompt || undefined, snapshot: session.snapshot, sshState: session.sshState, tools: session.tools };
  }
  subscribe(listener: AgentViewListener): void { this.listeners.add(listener); }
  unsubscribe(listener: AgentViewListener): void { this.listeners.delete(listener); }
  private publish(session: ManagedAgent): void {
    const view = this.view(session.taskId); session.acceptedPrompt = ''; this.listeners.forEach((listener: AgentViewListener) => listener(view));
  }
  isEnabled(taskId: string): boolean { try { return this.cache.get(taskId).enabled; } catch (_) { return false; } }
  async selectAccount(taskId: string, accountId: string): Promise<void> {
    const session = this.session(taskId);
    if (session.busy || session.sending || session.snapshot?.activeRunId) throw new Error('当前任务执行中，请结束后再切换账号');
    const account = (await AgentAccountRuntime.store().list()).find((item: AgentAccountInfo) => item.id === accountId);
    if (account && !validAgentProvider(account.provider)) throw new Error('此模型供应商暂不支持，请在设置中选择国内供应商');
    const record = this.cache.get(taskId);
    if (record.pending) {
      if (!session.connected || !session.rpc) throw new Error('请先重连，确认上次消息是否已被接受');
      session.busy = true; this.publish(session);
      try {
        const result = await session.rpc.request('run.lookup', { sessionId: taskId, requestId: record.pending.requestId });
        if (result.accepted === true) session.acceptedPrompt = record.pending.prompt;
        else if (result.accepted !== false) throw new Error('远端未能确认上次发送结果');
        record.pending = undefined; this.cache.put(record);
        if (result.accepted === true) {
          await this.synchronize(session);
          if (session.snapshot?.activeRunId) throw new Error('上次消息正在远端执行，请结束后再切换账号');
        }
      } finally { session.busy = false; this.publish(session); }
    }
    record.accountId = accountId; this.cache.put(record); session.accountId = accountId; this.publish(session);
  }
  private channel(session: ManagedAgent, onData: (data: string) => void): RemoteDataChannel {
    const generation = session.generation;
    const channel = new RemoteDataChannel(nativeSshDataTransport(), this.trust, CredentialRuntime.connections(), (state: TerminalState) => {
      if (session.generation !== generation || session.channel !== channel) return;
      session.sshState = state;
      if (session.connected && (state.phase === 'error' || state.phase === 'closed')) {
        session.connected = false; session.status = '连接已断开'; session.error = '远端任务不会因手机断线而停止，重连后同步进度';
        session.rpc?.close();
      }
      this.publish(session);
    }, (data: string) => { if (session.generation === generation && session.channel === channel) onData(data); });
    session.channel = channel; return channel;
  }
  private target(task: TaskSession, host: HostProfile): string {
    return JSON.stringify([host.id, host.hostname, host.port, host.username, task.directory]);
  }
  private automaticTarget(task: TaskSession, host: HostProfile): string {
    return JSON.stringify([this.target(task, host), host.authentication, host.credentialId]);
  }
  private prepareAutomaticTarget(session: ManagedAgent, target: string): void {
    if (session.automaticTarget === target) return;
    session.automaticTarget = target; session.automaticFailures = 0;
    session.automaticRetryAt = 0; session.automaticPaused = false;
  }
  private connectionFailed(session: ManagedAgent): void {
    session.automaticFailures += 1;
    session.automaticRetryAt = Date.now() + Math.min(60000, 5000 * Math.pow(2, Math.min(session.automaticFailures - 1, 4)));
  }
  /** Resume is reserved for entering a task or returning to the foreground, not ordinary view updates. */
  ensureConnected(task: TaskSession, host: HostProfile, resume: boolean = false): Promise<void> {
    const session = this.session(task.id); session.sourceTask = task; session.hostId = host.id;
    if (host.removed || host.isDemo || !host.credentialId ||
      (host.authentication !== 'password' && host.authentication !== 'privateKey')) return Promise.resolve();
    const connectionTarget = this.target(task, host);
    this.prepareAutomaticTarget(session, this.automaticTarget(task, host));
    if (session.resuming && session.target === connectionTarget) return session.resuming;
    if (session.connected && session.target === connectionTarget)
      return resume ? this.resumeConnected(session, task, host) : Promise.resolve();
    // In particular, keep the existing channel while it waits for host trust or authentication.
    if (session.connecting && session.target === connectionTarget) return session.connecting;
    if (!resume && (session.automaticPaused || Date.now() < session.automaticRetryAt)) return Promise.resolve();
    session.automaticPaused = false;
    return this.connect(task, host);
  }
  private resumeConnected(session: ManagedAgent, task: TaskSession, host: HostProfile): Promise<void> {
    const generation = session.generation; const rpc = session.rpc;
    // A suspended socket can still look connected until its first foreground poll.
    // Keep the conversation visible while confirming it, then reconnect only once if it is stale.
    const operation = Promise.resolve().then(async (): Promise<void> => {
      try {
        if (!rpc) throw new Error('Agent 连接已失效');
        const hello = await rpc.request('hello', { protocolVersion: 1 }, 5000);
        if (hello.protocolVersion !== 1) throw new Error('远端协议不兼容');
      } catch (error) {
        if (session.generation !== generation || session.rpc !== rpc) throw new Error('连接已取消');
        session.connected = false;
        await this.connect(task, host);
      }
    });
    session.resuming = operation;
    operation.finally(() => { if (session.resuming === operation) session.resuming = undefined; }).catch(() => {});
    return operation;
  }
  /** Saving a configured credential resumes only the task's waiting authentication, including later bootstrap channels. */
  savedHostUpdated(host: HostProfile): void {
    if (host.removed || host.isDemo || !host.credentialId ||
      (host.authentication !== 'password' && host.authentication !== 'privateKey')) return;
    this.sessions.forEach((session: ManagedAgent) => {
      const task = session.sourceTask;
      if (session.hostId !== host.id || !task || session.connected) return;
      if (session.sshState.phase !== 'auth' || session.sshState.credentialBusy || !session.channel ||
        !session.connectionHost || session.target !== this.target(task, host)) return;
      session.connectionHost.authentication = host.authentication; session.connectionHost.credentialId = host.credentialId;
      this.prepareAutomaticTarget(session, this.automaticTarget(task, host));
      session.channel.selectCredential(host.credentialId!, host.authentication);
    });
  }
  connect(task: TaskSession, host: HostProfile): Promise<void> {
    const session = this.session(task.id); session.sourceTask = task; session.hostId = host.id;
    if (host.removed || host.isDemo) { this.disconnect(task.id); return Promise.reject(new Error('请选择可用的真实 SSH 连接')); }
    const target = this.target(task, host);
    this.prepareAutomaticTarget(session, this.automaticTarget(task, host));
    try {
      const pending = this.cache.get(task.id).pending;
      if (pending && pending.target !== target) throw new Error('待确认请求属于原连接，请恢复原连接并同步，或在新的会话中使用此连接');
    } catch (error) {
      this.connectionFailed(session); session.error = (error as Error).message; this.publish(session);
      return Promise.reject(new Error(session.error));
    }
    if (session.target && session.target !== target) {
      this.disconnect(task.id); session.snapshot = undefined; session.tools = [];
      this.prepareAutomaticTarget(session, this.automaticTarget(task, host));
    }
    session.target = target;
    session.automaticPaused = false;
    if (session.connected) return Promise.resolve();
    if (session.connecting) return session.connecting;
    const connectionHost: HostProfile = { id: host.id, name: host.name, hostname: host.hostname,
      port: host.port, username: host.username, authentication: host.authentication, credentialId: host.credentialId };
    session.connectionHost = connectionHost;
    // Install the shared promise before any status publish can re-enter ensureConnected.
    session.generation += 1; const generation = session.generation;
    const operation = Promise.resolve().then(() => this.connectOnce(session, task, connectionHost, generation));
    session.connecting = operation;
    operation.finally(() => { if (session.connecting === operation) session.connecting = undefined; }).catch(() => {});
    return operation;
  }
  /** Fixed stage names and elapsed durations only: no hostnames, paths, prompts or credentials. */
  private timing(generation: number, stage: string, elapsed: number): void {
    try { hilog.info(0x0000, 'NervletAgentConnect', 'attempt=%{public}d stage=%{public}s elapsedMs=%{public}d',
      generation, stage, Math.max(0, elapsed)); } catch (_) { /* diagnostics must not affect a connection */ }
  }
  private async attachedRequest(session: ManagedAgent, method: string, params: AgentParams): Promise<AgentResult> {
    const channel = session.channel!; const rpc = session.rpc!;
    // A missing executable can close between native polls. Do not wait 45 seconds for a hello that cannot arrive.
    const ended = channel.done.then((result): AgentResult => {
      if (result.exitCode === REMOTE_INSTALLATION_MISSING_EXIT_CODE && result.stderr.trim() === REMOTE_INSTALLATION_MISSING_SENTINEL)
        throw new RemoteInstallationMissingError('远端组件缺失，正在重新准备');
      throw new Error('远端 Agent 通道已关闭（退出码 ' + result.exitCode + '）');
    });
    if (session.sshState.phase === 'closed' || session.sshState.phase === 'error') return await ended;
    const result = await Promise.race<AgentResult>([rpc.request(method, params), ended]);
    if (session.channel !== channel || session.rpc !== rpc) throw new Error('连接已取消');
    // Native polling delivers stdout before its closed/error state. The reply can resolve first
    // even though EOF is in the same poll; never mark that dead channel as connected.
    if (session.sshState.phase === 'closed' || session.sshState.phase === 'error') return await ended;
    return result;
  }
  private releaseChannel(session: ManagedAgent): void {
    const rpc = session.rpc; const channel = session.channel;
    // Detach ownership before closing: stale close callbacks must not publish into the next channel.
    session.rpc = undefined; session.channel = undefined;
    rpc?.close(); channel?.close();
  }
  private async connectOnce(session: ManagedAgent, task: TaskSession, host: HostProfile, generation: number): Promise<void> {
    if (session.generation !== generation) throw new Error('连接已取消');
    session.busy = true; session.error = '';
    session.status = session.snapshot ? '正在恢复 Agent 连接' : '正在连接 Agent';
    this.releaseChannel(session);
    session.restoring = true; session.restorationEvents = []; session.restorationBytes = 0; session.restorationError = '';
    const startedAt = Date.now(); let complete = false; this.publish(session);
    try {
      if (host.removed || host.isDemo) throw new Error('请选择可用的真实 SSH 连接');
      const local = this.cache.get(task.id); local.enabled = true; this.cache.put(local);
      const bootstrap = new RemoteBootstrap(this.context, (onData: (data: string) => void): RemoteDataChannel => {
        if (session.generation !== generation) throw new Error('连接已取消'); return this.channel(session, onData);
      }, (message: string) => { if (session.generation === generation) { session.status = message; this.publish(session); } },
      this.installations, (stage: string, elapsed: number) => this.timing(generation, stage, elapsed));
      let installation = await bootstrap.cached(host);
      if (session.generation !== generation) throw new Error('连接已取消');
      let hello: AgentResult;
      if (installation) {
        session.status = '正在恢复 Agent 连接'; this.publish(session);
        try {
          hello = await this.attach(session, host, installation, true, generation);
        } catch (error) {
          if (session.generation !== generation) throw new Error('连接已取消');
          // Only an authenticated, explicit missing-installation result can invalidate this hint.
          // Network failures, denied credentials, host trust and user cancellation never trigger a second handshake here.
          if (!(error instanceof RemoteInstallationMissingError)) throw new Error((error as Error).message);
          bootstrap.invalidate(host); this.timing(generation, 'cache-miss-remote', Date.now() - startedAt);
          this.releaseChannel(session);
          installation = await bootstrap.prepare(host);
          if (session.generation !== generation) throw new Error('连接已取消');
          hello = await this.attach(session, host, installation, true, generation);
        }
      } else {
        installation = await bootstrap.prepare(host);
        if (session.generation !== generation) throw new Error('连接已取消');
        hello = await this.attach(session, host, installation, true, generation);
      }
      if (session.generation !== generation) throw new Error('连接已取消');
      bootstrap.remember(host, installation);
      const params: AgentParams = { sessionId: task.id, cwd: task.directory, projectId: task.projectId, title: task.title };
      const syncStarted = Date.now();
      if (hello.capabilities?.includes('sessions.resume')) {
        const result = await this.attachedRequest(session, 'session.resume', params);
        if (session.generation !== generation) throw new Error('连接已取消');
        if (!result.snapshot) throw new Error('远端缺少会话快照');
        this.acceptSnapshot(session, result.snapshot, true);
      } else {
        const result = await this.attachedRequest(session, 'session.ensure', params);
        if (session.generation !== generation) throw new Error('连接已取消');
        this.acceptSnapshot(session, result as AgentSnapshot, true);
        const subscribed = await this.attachedRequest(session, 'session.subscribe', { sessionId: task.id, afterSeq: session.snapshot!.latestSeq });
        if (session.generation !== generation) throw new Error('连接已取消');
        if (!subscribed.snapshot) throw new Error('远端缺少会话快照');
        this.acceptSnapshot(session, subscribed.snapshot);
      }
      if (session.restorationError) throw new Error(session.restorationError);
      session.restoring = false;
      const events = session.restorationEvents; session.restorationEvents = []; session.restorationBytes = 0;
      for (const event of events) {
        if (session.generation !== generation) throw new Error('连接已取消');
        this.onEvent(session, event);
      }
      this.timing(generation, 'session-sync', Date.now() - syncStarted);
      if (session.generation !== generation) throw new Error('连接已取消');
      const pending = this.cache.get(task.id);
      if (pending.pending) {
        const lookupStarted = Date.now();
        const lookup = await this.attachedRequest(session, 'run.lookup', { sessionId: task.id, requestId: pending.pending.requestId });
        this.timing(generation, 'pending-lookup', Date.now() - lookupStarted);
        if (session.generation !== generation) throw new Error('连接已取消');
        if (lookup.accepted) { session.acceptedPrompt = pending.pending.prompt; pending.pending = undefined; this.cache.put(pending); }
      }
      session.connected = true; complete = true; session.status = this.statusLabel(session.snapshot!);
      session.automaticFailures = 0; session.automaticRetryAt = 0;
      this.publish(session);
    } catch (error) {
      if (session.generation === generation) {
        session.connected = false; session.error = (error as Error).message; session.status = 'Agent 未连接';
        this.connectionFailed(session);
        this.releaseChannel(session);
      }
      throw new Error((error as Error).message);
    } finally {
      this.timing(generation, complete ? 'total-ready' : 'total-incomplete', Date.now() - startedAt);
      if (session.generation === generation) {
        session.restoring = false; session.restorationEvents = []; session.restorationBytes = 0;
        session.busy = false; this.publish(session);
      }
    }
  }
  private async attach(session: ManagedAgent, host: HostProfile, installation: RemoteInstallation, allowUpgrade: boolean, generation: number): Promise<AgentResult> {
    if (session.generation !== generation) throw new Error('连接已取消');
    const channel = this.channel(session, (data: string) => session.rpc?.receive(data));
    const rpc = new AgentRpcClient(channel, (event: AgentEvent) => {
      if (session.generation === generation && session.channel === channel) this.onEvent(session, event);
    }, (reason: string) => {
      if (session.generation !== generation || session.rpc !== rpc) return;
      session.connected = false; session.status = '连接已断开'; session.error = reason;
      channel.close(); this.publish(session);
    });
    session.rpc = rpc;
    const sshStarted = Date.now();
    await channel.open(host, installation.command);
    if (session.generation !== generation) throw new Error('连接已取消');
    await channel.ready;
    if (session.generation !== generation) throw new Error('连接已取消');
    this.timing(generation, 'ssh-ready', Date.now() - sshStarted);
    const helloStarted = Date.now();
    const hello = await this.attachedRequest(session, 'hello', { protocolVersion: 1 });
    this.timing(generation, 'agent-hello', Date.now() - helloStarted);
    if (session.generation !== generation) throw new Error('连接已取消');
    if (hello.protocolVersion !== 1) throw new Error('远端协议不兼容');
    if (hello.version !== installation.version) {
      if (!allowUpgrade) throw new Error('远端升级未完成，请结束任务后重试');
      await rpc.request('server.shutdownIfIdle', {});
      if (session.generation !== generation) throw new Error('连接已取消');
      session.rpc = undefined; rpc.close(); channel.close();
      await new Promise<void>((resolve) => setTimeout(resolve, 300));
      return await this.attach(session, host, installation, false, generation);
    }
    return hello;
  }
  private validSnapshot(snapshot: AgentSnapshot): boolean {
    if (!snapshot || typeof snapshot.sessionId !== 'string' || typeof snapshot.cwd !== 'string' ||
      typeof snapshot.projectId !== 'string' || typeof snapshot.title !== 'string' ||
      !['idle', 'running', 'waiting_approval', 'failed', 'interrupted'].includes(snapshot.status) ||
      !Number.isSafeInteger(snapshot.latestSeq) || snapshot.latestSeq < 0 || typeof snapshot.updatedAt !== 'string' ||
      !Array.isArray(snapshot.messages) || !Array.isArray(snapshot.approvals)) return false;
    const active = snapshot.status === 'running' || snapshot.status === 'waiting_approval';
    if (active ? typeof snapshot.activeRunId !== 'string' || !snapshot.activeRunId : snapshot.activeRunId !== null) return false;
    if (snapshot.lastError && (typeof snapshot.lastError.code !== 'string' || typeof snapshot.lastError.message !== 'string')) return false;
    const messages = new Set<string>(); const approvals = new Set<string>();
    return snapshot.messages.every((message) => {
      if (!message || typeof message.id !== 'string' || !message.id || messages.has(message.id) ||
        typeof message.text !== 'string' || typeof message.runId !== 'string' || !message.runId ||
        (message.role !== 'user' && message.role !== 'assistant') || typeof message.createdAt !== 'string') return false;
      messages.add(message.id); return true;
    }) && snapshot.approvals.every((approval) => {
      if (!approval || typeof approval.approvalId !== 'string' || !approval.approvalId || approvals.has(approval.approvalId) ||
        approval.runId !== snapshot.activeRunId || typeof approval.toolCallId !== 'string' || !approval.toolCallId ||
        typeof approval.toolName !== 'string' || !approval.toolName || !approval.input || typeof approval.input !== 'object' ||
        Array.isArray(approval.input) || typeof approval.createdAt !== 'string') return false;
      approvals.add(approval.approvalId); return true;
    });
  }
  private acceptSnapshot(session: ManagedAgent, snapshot: AgentSnapshot, replace: boolean = false): void {
    if (!this.validSnapshot(snapshot) || snapshot.sessionId !== session.taskId) throw new Error('远端会话数据无效');
    if (!replace && session.snapshot && snapshot.latestSeq < session.snapshot.latestSeq) return;
    session.snapshot = snapshot; session.status = this.statusLabel(snapshot); session.error = snapshot.lastError?.message ?? '';
  }
  private statusLabel(snapshot: AgentSnapshot): string {
    if (snapshot.status === 'running') return '正在远端执行';
    if (snapshot.status === 'waiting_approval') return '等待你确认';
    if (snapshot.status === 'failed') return '执行失败';
    if (snapshot.status === 'interrupted') return '执行已中断';
    return 'Agent 已就绪';
  }
  private onEvent(session: ManagedAgent, event: AgentEvent): void {
    if (event.sessionId !== session.taskId) return;
    // Promise continuations run after receive() has decoded the whole SSH chunk. Buffer live events
    // until its snapshot is installed, including when both arrive in that same chunk.
    if (session.restoring) {
      if (session.restorationError) return;
      session.restorationBytes += JSON.stringify(event).length;
      if (session.restorationEvents.length >= 4096 || session.restorationBytes > 4 * 1024 * 1024) {
        session.restorationError = '恢复期间的增量数据超过限制，请重连同步';
        session.rpc?.close(session.restorationError); return;
      }
      session.restorationEvents.push(event); return;
    }
    if (!session.snapshot || event.seq <= session.snapshot.latestSeq) return;
    try {
      session.snapshot = applyAgentEvent(session.snapshot, event);
      if (event.type === 'run.started' && event.data.requestId) {
        const local = this.cache.get(session.taskId);
        if (local.pending?.requestId === event.data.requestId) {
          session.acceptedPrompt = local.pending.prompt; local.pending = undefined; this.cache.put(local);
        }
      }
      session.status = this.statusLabel(session.snapshot);
      session.error = session.snapshot.lastError?.message ?? '';
      if (event.type === 'tool.started') session.tools = session.tools.concat(['正在执行 ' + (event.data.toolName ?? '工具')]).slice(-12);
      if (event.type === 'tool.completed') session.tools = session.tools.concat([(event.data.isError ? '失败：' : '完成：') +
        (event.data.toolName ?? '工具') + '\n' + (event.data.text ?? '').slice(-3000)]).slice(-12);
      this.publish(session);
    } catch (_) { this.synchronize(session); }
  }
  private async synchronize(session: ManagedAgent): Promise<void> {
    if (!session.rpc || session.synchronizing) return;
    session.synchronizing = true; const generation = session.generation; const rpc = session.rpc;
    try {
      const result = await rpc.request('session.subscribe', { sessionId: session.taskId, afterSeq: 0 });
      if (session.generation === generation && result.snapshot) this.acceptSnapshot(session, result.snapshot);
    } catch (error) { if (session.generation === generation) session.error = (error as Error).message; }
    finally { if (session.generation === generation) { session.synchronizing = false; this.publish(session); } }
  }
  async send(task: TaskSession, host: HostProfile): Promise<void> {
    const session = this.session(task.id);
    if (session.busy || session.sending) throw new Error('正在准备连接，请稍候');
    session.sending = true; session.error = ''; this.publish(session);
    let apiKey = ''; let requestSent = false; let pendingCreated = false;
    try {
      const before = this.cache.get(task.id);
      if (!before.pending && !task.draft.trim()) return;
      if (!before.pending && !(await AgentAccountRuntime.store().list()).some((account: AgentAccountInfo) => validAgentProvider(account.provider)))
        throw new Error('请先在设置中添加并选择模型账号');
      await this.connect(task, host);
      const local = this.cache.get(task.id);
      // Reconnection may have confirmed a previously accepted request without needing credentials.
      if (before.pending && !local.pending) return;
      if (local.pending) {
        const lookup = await session.rpc!.request('run.lookup', { sessionId: task.id, requestId: local.pending.requestId });
        if (lookup.accepted === true) {
          session.acceptedPrompt = local.pending.prompt; local.pending = undefined; this.cache.put(local); return;
        }
        if (lookup.accepted !== false) throw new Error('远端未能确认上次发送结果');
      }
      const accounts = await AgentAccountRuntime.store().list();
      const selectedId = local.pending?.accountId || session.accountId || accounts.find((item: AgentAccountInfo) => validAgentProvider(item.provider))?.id || '';
      const account = accounts.find((item: AgentAccountInfo) => item.id === selectedId);
      if (!account) throw new Error('请先在设置中添加并选择模型账号');
      if (!validAgentProvider(account.provider)) throw new Error('此模型供应商暂不支持，请选择国内供应商后重试');
      const model: AgentModel = { provider: account.provider, modelId: account.model, baseUrl: account.baseUrl };
      if (local.pending && (local.pending.model.provider !== model.provider || local.pending.model.modelId !== model.modelId ||
        local.pending.model.baseUrl !== model.baseUrl)) throw new Error('待确认消息的模型配置已变更，请先恢复原配置后重试');
      pendingCreated = local.pending === undefined;
      const pending: PendingAgentRun = local.pending ?? { requestId: 'run-' + Date.now() + '-' + Math.floor(Math.random() * 100000000),
        prompt: task.draft.trim(), accountId: account.id, model, target: this.target(task, host) };
      local.enabled = true; local.accountId = account.id; local.pending = pending; this.cache.put(local);
      session.accountId = account.id;
      apiKey = await AgentAccountRuntime.store().readKeyForConnection(account.id);
      if (!session.connected || !session.rpc) throw new Error('连接已断开，请重连后重试发送');
      requestSent = true;
      const result = await session.rpc.request('run.start', { sessionId: task.id, requestId: pending.requestId,
        prompt: pending.prompt, model: pending.model, credential: { apiKey } });
      if (!result.accepted) throw new Error('远端尚未接受消息');
      local.pending = undefined; this.cache.put(local);
      session.acceptedPrompt = pending.prompt;
    } catch (error) {
      const rejected = requestSent && error instanceof AgentRemoteError &&
        ['INVALID_ARGUMENT', 'INVALID_MODEL', 'INVALID_CREDENTIAL', 'SDK_MISSING', 'SESSION_NOT_FOUND',
          'RUN_ACTIVE', 'CAPACITY_EXCEEDED', 'WORKSPACE_BUSY', 'STATE_LIMIT'].includes((error as AgentRemoteError).code);
      if ((pendingCreated && !requestSent) || rejected) {
        // Only definite non-delivery can release the outbox. Transport uncertainty retains its stable ID.
        try {
          const local = this.cache.get(task.id);
          if (local.pending && local.pending.target === this.target(task, host)) {
            local.pending = undefined; this.cache.put(local);
          }
        } catch (_) {}
      }
      session.error = (error as Error).message; throw new Error(session.error);
    } finally { apiKey = ''; session.sending = false; this.publish(session); }
  }
  async verify(account: AgentAccountInfo, task: TaskSession | undefined): Promise<AgentAccountValidation> {
    if (!validAgentProvider(account.provider)) throw new Error('此模型供应商暂不支持，请在设置中选择国内供应商');
    if (!agentSupportsValidation(account.provider)) throw new Error('此服务暂不提供模型列表验证；保存后可直接用于任务，不会自动发送生成请求');
    if (!task) throw new Error('请先进入一个项目会话并连接远端 Agent，再验证账号');
    const session = this.session(task.id);
    if (!session.connected || !session.rpc) throw new Error('请先连接当前项目的远端 Agent，再验证账号');
    let apiKey = '';
    try {
      apiKey = await AgentAccountRuntime.store().readKeyForConnection(account.id);
      const result = await session.rpc.request('credentials.check', { model: { provider: account.provider,
        modelId: account.model, baseUrl: account.baseUrl }, credential: { apiKey } });
      if (result.valid === true && result.modelAvailable !== true) {
        throw new Error('已连接模型服务，但列表未确认所选模型或别名；这不代表 Key 无效，可核对模型权限后直接用于任务');
      }
      return result.valid === true && result.modelAvailable === true ? 'verified' : 'failed';
    } finally { apiKey = ''; }
  }
  async stop(taskId: string): Promise<void> {
    const session = this.session(taskId); const runId = session.snapshot?.activeRunId;
    if (!session.connected || !session.rpc || !runId) throw new Error('请先重连以确认远端任务状态');
    await session.rpc.request('run.stop', { sessionId: taskId, runId });
  }
  async approve(taskId: string, approvalId: string, decision: string): Promise<void> {
    const session = this.session(taskId);
    const approval = session.snapshot?.approvals.find((item) => item.approvalId === approvalId);
    if (!session.connected || !session.rpc || !approval) throw new Error('审批已失效或连接已断开，请重新同步');
    await session.rpc.request('approval.respond', { sessionId: taskId, runId: approval.runId, approvalId, decision });
  }
  connection(taskId: string): RemoteDataChannel | undefined { return this.session(taskId).channel; }
  disconnect(taskId: string): void {
    const session = this.session(taskId); session.generation += 1; session.connected = false;
    session.automaticPaused = true; session.connecting = undefined; session.resuming = undefined; session.synchronizing = false;
    session.restoring = false; session.restorationEvents = []; session.restorationBytes = 0; session.restorationError = '';
    session.rpc?.close(); session.channel?.close(); session.rpc = undefined; session.channel = undefined; session.busy = false;
    session.status = '已断开连接'; session.error = '远端任务继续执行，重新连接可同步结果'; this.publish(session);
  }
  assertCanForget(taskId: string): void {
    const record = this.cache.get(taskId);
    if (!record.enabled) return;
    const session = this.session(taskId);
    if (!session.connected || !session.snapshot) throw new Error('请先恢复并重连此会话，确认远端任务状态后再清理历史');
    if (session.busy || session.sending || session.snapshot.activeRunId || record.pending)
      throw new Error('此会话仍有执行中或待确认的任务，请先处理完成再清理历史');
  }
  forget(taskId: string): void {
    this.disconnect(taskId); this.sessions.delete(taskId);
    // The workspace deletion is already durable; an orphan routing record must not undo it.
    try { this.cache.remove(taskId); } catch (_) {}
  }
  detachAll(): void { this.sessions.forEach((session: ManagedAgent) => this.disconnect(session.taskId)); }
}
