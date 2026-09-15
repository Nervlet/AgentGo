import { attachmentPrompt, attachmentTarget } from '../workspace/TaskAttachment';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HostProfile } from '../ssh/HostProfile';
import { TaskSession } from '../workspace/WorkbenchModels';
import { AgentAccountInfo, AgentAccountValidation, validAgentProvider, agentSupportsValidation, agentProviderModels, defaultAgentModel, agentSessionModelId, agentThinkingLevels, agentModelThinkingLevel } from './AgentAccount';
import { AgentEvent, AgentSnapshot, AgentModel, AgentResult, AgentParams } from './AgentProtocol';
import { applyAgentEvent, validAgentMessage } from './AgentState';
import { SshConnectionState } from '../ssh/SshConnectionState';
import { nativeSshDataTransport } from '../ssh/SshCore';
import { KnownHostsStore } from '../ssh/KnownHostsStore';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { AgentAccountRuntime } from './AgentAccountRuntime';
import { SshExecChannel } from '../ssh/SshExecChannel';
import { RemoteBootstrap, RemoteInstallation, REMOTE_INSTALLATION_MISSING_SENTINEL, REMOTE_INSTALLATION_MISSING_EXIT_CODE } from './RemoteBootstrap';
import { RemoteInstallationCache } from './RemoteInstallationCache';
import { AgentRpcClient, AgentRemoteError } from './AgentRpcClient';
import { AgentSessionCache, PendingAgentRun } from './AgentSessionCache';
export interface AgentView {
  taskId: string; connected: boolean; busy: boolean; status: string; error: string; accountId: string; modelId: string; thinkingLevel: string;
  snapshot?: AgentSnapshot; acceptedPrompt?: string; sshState: SshConnectionState; tools: string[];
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
  backgroundPaused: boolean = false;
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
  modelId: string = '';
  thinkingLevel: string = '';
  snapshot?: AgentSnapshot;
  sshState: SshConnectionState = { phase: 'idle', message: '尚未连接', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  tools: string[] = [];
  channel?: SshExecChannel;
  rpc?: AgentRpcClient;
  connecting?: Promise<void>;
  cancelConnecting?: () => void;
  resuming?: Promise<void>;
  synchronizing: boolean = false;
  restoring: boolean = false;
  restorationEvents: AgentEvent[] = [];
  restorationBytes: number = 0;
  restorationError: string = '';
}
export class AgentRuntime {
  private static current?: AgentRuntime;
  private static active: boolean = true;
  private foregroundActive: boolean = AgentRuntime.active;
  private foregroundEpoch: number = 0;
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
  static foreground(active: boolean): void {
    AgentRuntime.active = active; AgentRuntime.current?.setForeground(active);
  }
  private setForeground(active: boolean): void {
    this.foregroundActive = active;
    if (active) return;
    this.foregroundEpoch += 1;
    this.sessions.forEach((session: ManagedAgent) => {
      if (!session.connecting || session.connected) return;
      const state = session.sshState;
      // Human trust/credential decisions remain pending; lifecycle interruption is not one.
      if (state.requiresInteraction === true && (state.phase === 'verify' || state.phase === 'auth')) return;
      this.pauseConnection(session);
    });
  }
  private pauseConnection(session: ManagedAgent): void {
    const generation = session.generation; session.generation += 1;
    session.backgroundPaused = true; session.connected = false;
    session.cancelConnecting?.(); session.cancelConnecting = undefined;
    session.connecting = undefined; session.resuming = undefined; session.synchronizing = false;
    session.restoring = false; session.restorationEvents = []; session.restorationBytes = 0; session.restorationError = '';
    this.releaseChannel(session); session.busy = false;
    session.status = '已暂停准备，返回 App 后自动继续'; session.error = '';
    session.sshState = { phase: 'closed', message: session.status, fingerprint: '', previousFingerprint: '',
      keyType: '', generation: session.generation, requiresInteraction: false };
    this.timing(generation, 'background-pause', 0); this.publish(session);
  }
  static manager(): AgentRuntime {
    if (!AgentRuntime.current) throw new Error('Agent 尚未初始化'); return AgentRuntime.current;
  }
  private session(taskId: string): ManagedAgent {
    let session = this.sessions.get(taskId);
    if (!session) {
      session = new ManagedAgent(); session.taskId = taskId;
      try {
        const saved = this.cache.get(taskId);
        session.accountId = saved.pending?.accountId ?? saved.accountId;
        session.modelId = saved.pending?.model.modelId ?? saved.modelId ?? '';
        session.thinkingLevel = saved.pending ? (saved.pending.model.thinkingLevel ?? '') : (saved.thinkingLevel ?? '');
      } catch (error) { session.error = (error as Error).message; }
      this.sessions.set(taskId, session);
    }
    return session;
  }
  view(taskId: string): AgentView {
    const session = this.session(taskId);
    return { taskId, connected: session.connected, busy: session.busy || session.sending, status: session.status, error: session.error,
      accountId: session.accountId, modelId: session.modelId, thinkingLevel: session.thinkingLevel, acceptedPrompt: session.acceptedPrompt || undefined, snapshot: session.snapshot, sshState: session.sshState, tools: session.tools };
  }
  subscribe(listener: AgentViewListener): void { this.listeners.add(listener); }
  unsubscribe(listener: AgentViewListener): void { this.listeners.delete(listener); }
  private publish(session: ManagedAgent): void {
    const view = this.view(session.taskId); session.acceptedPrompt = ''; this.listeners.forEach((listener: AgentViewListener) => listener(view));
  }
  isEnabled(taskId: string): boolean { try { return this.cache.get(taskId).enabled; } catch (_) { return false; } }
  async selectModel(taskId: string, accountId: string, modelId: string, thinkingLevel?: string): Promise<void> {
    const session = this.session(taskId);
    if (session.busy || session.sending || session.snapshot?.activeRunId) throw new Error('当前任务执行中，请结束后再切换模型');
    session.busy = true; this.publish(session);
    try {
      const account = (await AgentAccountRuntime.store().list()).find((item: AgentAccountInfo) => item.id === accountId);
      if (!account) throw new Error('该供应商配置已移除，请重新配置或选择其他模型');
      if (!validAgentProvider(account.provider)) throw new Error('此模型供应商暂不支持，请在设置中选择国内供应商');
      if (!agentProviderModels(account.provider).some((item) => item.id === modelId)) throw new Error('该供应商不支持此模型，请重新选择');
      if (thinkingLevel !== undefined && !agentThinkingLevels(account.provider, modelId).includes(thinkingLevel))
        throw new Error('此模型不支持所选推理强度');
      const level = agentModelThinkingLevel(account.provider, modelId, thinkingLevel ?? session.thinkingLevel);
      const record = this.cache.get(taskId);
      if (record.pending) {
        if (!session.connected || !session.rpc) throw new Error('请先重连，确认上次消息是否已被接受');
        const result = await session.rpc.request('run.lookup', { sessionId: taskId, requestId: record.pending.requestId });
        if (result.accepted === true) session.acceptedPrompt = record.pending.prompt;
        else if (result.accepted !== false) throw new Error('远端未能确认上次发送结果');
        record.pending = undefined; this.cache.put(record);
        if (result.accepted === true) await this.synchronize(session);
      }
      if (session.snapshot?.activeRunId) throw new Error('消息正在远端执行，请结束后再切换模型');
      const updated = this.cache.get(taskId);
      updated.accountId = accountId; updated.modelId = modelId; updated.thinkingLevel = level; this.cache.put(updated);
      session.accountId = accountId; session.modelId = modelId; session.thinkingLevel = level;
    } finally { session.busy = false; this.publish(session); }
  }
  private channel(session: ManagedAgent, onData: (data: string) => void): SshExecChannel {
    const generation = session.generation;
    const channel = new SshExecChannel(nativeSshDataTransport(), this.trust, CredentialRuntime.connections(), (state: SshConnectionState) => {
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
    if (host.removed || !host.credentialId || !this.foregroundActive ||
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
    if (host.removed || !host.credentialId ||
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
    if (host.removed) { this.disconnect(task.id); return Promise.reject(new Error('请选择可用的真实 SSH 连接')); }
    if (!this.foregroundActive) return Promise.reject(new Error('请返回 App 后连接'));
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
    session.automaticPaused = false; session.backgroundPaused = false;
    if (session.connected) return Promise.resolve();
    if (session.connecting) return session.connecting;
    const connectionHost: HostProfile = { id: host.id, name: host.name, hostname: host.hostname,
      port: host.port, username: host.username, authentication: host.authentication, credentialId: host.credentialId };
    session.connectionHost = connectionHost;
    // Install the shared promise before any status publish can re-enter ensureConnected.
    session.generation += 1; const generation = session.generation;
    let cancel: () => void = (): void => {};
    const cancellation = new Promise<void>((_resolve, reject) => { cancel = (): void => reject(new Error('连接已取消')); });
    session.cancelConnecting = cancel;
    const operation = Promise.race<void>([
      Promise.resolve().then(() => this.connectOnce(session, task, connectionHost, generation)), cancellation
    ]);
    session.connecting = operation;
    operation.finally(() => {
      if (session.connecting === operation) session.connecting = undefined;
      if (session.cancelConnecting === cancel) session.cancelConnecting = undefined;
    }).catch(() => {});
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
      if (host.removed) throw new Error('请选择可用的真实 SSH 连接');
      const local = this.cache.get(task.id); local.enabled = true; this.cache.put(local);
      const bootstrap = new RemoteBootstrap(this.context, (onData: (data: string) => void): SshExecChannel => {
        if (session.generation !== generation) throw new Error('连接已取消'); return this.channel(session, onData);
      }, (message: string) => { if (session.generation === generation) { session.status = message; this.publish(session); } },
      this.installations, (stage: string, elapsed: number) => this.timing(generation, stage, elapsed),
      (): boolean => session.generation !== generation || !this.foregroundActive, task.id);
      let installation = await bootstrap.cached(host);
      if (session.generation !== generation) throw new Error('连接已取消');
      if (installation) {
        session.status = '正在恢复 Agent 连接'; this.publish(session);
        try {
          await this.attach(session, host, installation, true, generation);
        } catch (error) {
          if (session.generation !== generation) throw new Error('连接已取消');
          // Only an authenticated, explicit missing-installation result can invalidate this hint.
          // Network failures, denied credentials, host trust and user cancellation never trigger a second handshake here.
          if (!(error instanceof RemoteInstallationMissingError)) throw new Error((error as Error).message);
          bootstrap.invalidate(host); this.timing(generation, 'cache-miss-remote', Date.now() - startedAt);
          this.releaseChannel(session);
          installation = await bootstrap.prepare(host);
          if (session.generation !== generation) throw new Error('连接已取消');
          await this.attach(session, host, installation, true, generation);
        }
      } else {
        installation = await bootstrap.prepare(host);
        if (session.generation !== generation) throw new Error('连接已取消');
        await this.attach(session, host, installation, true, generation);
      }
      if (session.generation !== generation) throw new Error('连接已取消');
      bootstrap.remember(host, installation);
      const params: AgentParams = { sessionId: task.id, cwd: task.directory, projectId: task.projectId, title: task.title };
      const syncStarted = Date.now();
      const result = await this.attachedRequest(session, 'session.resume', params);
      if (session.generation !== generation) throw new Error('连接已取消');
      if (!result.snapshot) throw new Error('远端缺少会话快照');
      this.acceptSnapshot(session, result.snapshot, true);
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
  private async attach(session: ManagedAgent, host: HostProfile, installation: RemoteInstallation, allowUpgrade: boolean, generation: number): Promise<void> {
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
    if (!Array.isArray(hello.capabilities) || !hello.capabilities.includes('sessions.resume'))
      throw new Error('远端 Agent 缺少 sessions.resume 能力，请更新远端组件后重试');
  }
  private validSnapshot(snapshot: AgentSnapshot): boolean {
    if (!snapshot || typeof snapshot.sessionId !== 'string' || typeof snapshot.cwd !== 'string' ||
      typeof snapshot.projectId !== 'string' || typeof snapshot.title !== 'string' ||
      !['idle', 'running', 'failed', 'interrupted'].includes(snapshot.status) ||
      !Number.isSafeInteger(snapshot.latestSeq) || snapshot.latestSeq < 0 || typeof snapshot.updatedAt !== 'string' ||
      !Array.isArray(snapshot.messages)) return false;
    const active = snapshot.status === 'running';
    if (active ? typeof snapshot.activeRunId !== 'string' || !snapshot.activeRunId : snapshot.activeRunId !== null) return false;
    if (snapshot.lastError && (typeof snapshot.lastError.code !== 'string' || typeof snapshot.lastError.message !== 'string')) return false;
    const messages = new Set<string>();
    return snapshot.messages.every((message) => {
      if (!validAgentMessage(message) || messages.has(message.id)) return false;
      messages.add(message.id); return true;
    });
  }
  private acceptSnapshot(session: ManagedAgent, snapshot: AgentSnapshot, replace: boolean = false): void {
    if (!this.validSnapshot(snapshot) || snapshot.sessionId !== session.taskId) throw new Error('远端会话数据无效');
    if (!replace && session.snapshot && snapshot.latestSeq < session.snapshot.latestSeq) return;
    session.snapshot = snapshot; session.status = this.statusLabel(snapshot); session.error = snapshot.lastError?.message ?? '';
  }
  private statusLabel(snapshot: AgentSnapshot): string {
    if (snapshot.status === 'running') return '正在远端执行';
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
    let apiKey = ''; let requestSent = false; let pendingCreated = false; let operationGeneration = session.generation;
    const foregroundEpoch = this.foregroundEpoch;
    try {
      const before = this.cache.get(task.id);
      const prompt = before.pending ? before.pending.prompt : attachmentPrompt(task.draft, task.attachments, attachmentTarget(host, task.directory));
      if (!prompt) return;
      if (!before.pending && !(await AgentAccountRuntime.store().list()).some((account: AgentAccountInfo) => validAgentProvider(account.provider)))
        throw new Error('请先在设置中配置模型供应商');
      if (session.generation !== operationGeneration || foregroundEpoch !== this.foregroundEpoch || !this.foregroundActive)
        throw new Error('连接已取消');
      const connection = this.connect(task, host); operationGeneration = session.generation;
      await connection;
      if (session.generation !== operationGeneration || foregroundEpoch !== this.foregroundEpoch || !this.foregroundActive)
        throw new Error('连接已取消');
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
      if (session.generation !== operationGeneration || foregroundEpoch !== this.foregroundEpoch || !this.foregroundActive)
        throw new Error('连接已取消');
      const selectedId = local.pending?.accountId || session.accountId || accounts.find((item: AgentAccountInfo) => validAgentProvider(item.provider))?.id || '';
      const account = accounts.find((item: AgentAccountInfo) => item.id === selectedId);
      if (!account) throw new Error('请先在设置中配置模型供应商');
      if (!validAgentProvider(account.provider)) throw new Error('此模型供应商暂不支持，请重新选择');
      const configuredModel: AgentModel = { provider: account.provider,
        modelId: agentSessionModelId(account, session.modelId), baseUrl: account.baseUrl, config: account.config,
        thinkingLevel: agentModelThinkingLevel(account.provider, agentSessionModelId(account, session.modelId), session.thinkingLevel) };
      const model: AgentModel = local.pending?.model ?? configuredModel;
      if (!local.pending && !agentProviderModels(account.provider).some((item) => item.id === model.modelId))
        throw new Error('所选模型不在当前支持目录中，请在聊天中重新选择');
      if (local.pending && (local.pending.model.provider !== account.provider || local.pending.model.baseUrl !== account.baseUrl ||
        JSON.stringify(local.pending.model.config) !== JSON.stringify(account.config))) throw new Error('待确认消息的模型配置已变更，请先恢复原配置后重试');
      pendingCreated = local.pending === undefined;
      const pending: PendingAgentRun = local.pending ?? { requestId: 'run-' + Date.now() + '-' + Math.floor(Math.random() * 100000000),
        prompt, accountId: account.id, model, target: this.target(task, host) };
      local.enabled = true; local.accountId = account.id; local.modelId = model.modelId; local.thinkingLevel = model.thinkingLevel; local.pending = pending; this.cache.put(local);
      session.accountId = account.id; session.modelId = model.modelId; session.thinkingLevel = model.thinkingLevel ?? '';
      apiKey = await AgentAccountRuntime.store().readKeyForConnection(account.id);
      if (session.generation !== operationGeneration || foregroundEpoch !== this.foregroundEpoch || !this.foregroundActive)
        throw new Error('连接已取消');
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
      const message = (error as Error).message;
      if (session.generation === operationGeneration && foregroundEpoch === this.foregroundEpoch && !session.backgroundPaused)
        session.error = message;
      throw new Error(message);
    } finally { apiKey = ''; session.sending = false; this.publish(session); }
  }
  async verify(account: AgentAccountInfo, task: TaskSession | undefined): Promise<AgentAccountValidation> {
    if (!validAgentProvider(account.provider)) throw new Error('此模型供应商暂不支持，请在设置中重新选择');
    if (!agentSupportsValidation(account.provider)) throw new Error('此服务暂不提供模型列表验证；保存后可直接用于任务，不会自动发送生成请求');
    if (!task) throw new Error('请先进入一个项目会话并连接远端 Agent，再验证账号');
    const session = this.session(task.id);
    if (!session.connected || !session.rpc) throw new Error('请先连接当前项目的远端 Agent，再验证账号');
    let apiKey = '';
    try {
      apiKey = await AgentAccountRuntime.store().readKeyForConnection(account.id);
      const model: AgentModel = { provider: account.provider,
        modelId: defaultAgentModel(account.provider), baseUrl: account.baseUrl, config: account.config };
      const result = await session.rpc.request('credentials.check', { model, credential: { apiKey } });
      // Settings verify provider access, not a particular model or its inference quota.
      return result.valid === true ? 'verified' : 'failed';
    } finally { apiKey = ''; }
  }
  async stop(taskId: string): Promise<void> {
    const session = this.session(taskId); const runId = session.snapshot?.activeRunId;
    if (!session.connected || !session.rpc || !runId) throw new Error('请先重连以确认远端任务状态');
    await session.rpc.request('run.stop', { sessionId: taskId, runId });
  }
  connection(taskId: string): SshExecChannel | undefined { return this.session(taskId).channel; }
  disconnect(taskId: string): void {
    const session = this.session(taskId); session.generation += 1; session.connected = false;
    session.automaticPaused = true; session.backgroundPaused = false;
    session.cancelConnecting?.(); session.cancelConnecting = undefined; session.connecting = undefined; session.resuming = undefined; session.synchronizing = false;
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
