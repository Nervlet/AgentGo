import { validAgentWorkspace } from './AgentWorkspace';
import { NetworkProxyRemote } from '../network/NetworkProxyRemote';
import { AgentTurnChanges, AgentFileChange } from './AgentProtocol';
import { validAgentTurnChanges } from './AgentState';
import { sessionDeletionPending } from '../workspace/SessionDeletion';
import { attachmentPrompt, attachmentTarget, attachmentImageInputs } from '../workspace/TaskAttachment';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HostProfile } from '../ssh/HostProfile';
import { TaskSession } from '../workspace/WorkbenchModels';
import { AgentProvider, AgentAccountInfo, AgentAccountValidation, validAgentProvider, agentSupportsValidation, agentProviderModels, agentAccountModels, defaultAgentModel, agentSessionModelId, agentThinkingLevels, agentModelThinkingLevel } from './AgentAccount';
import { AgentCredential, AgentEvent, AgentSnapshot, AgentModel, AgentImageInput, AgentResult, AgentParams, AgentQueuedMessage, AgentQueueMode, AgentUsage, AgentActivity, AgentResource, AgentDetail, AgentNavigation, AgentNavigationEntry } from './AgentProtocol';
import { applyAgentEvent, mergeAgentHistory, validAgentMessage, validAgentQueue, validAgentUsage, validAgentActivity, validAgentHistory, validAgentToolDiff, copyAgentQueue, validAgentResources, validAgentNavigation } from './AgentState';
import { SshConnectionState } from '../ssh/SshConnectionState';
import { nativeSshDataTransport } from '../ssh/SshCore';
import { KnownHostsStore } from '../ssh/KnownHostsStore';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { AgentAccountRuntime } from './AgentAccountRuntime';
import { SshExecChannel } from '../ssh/SshExecChannel';
import { RemoteBootstrap, RemoteInstallation, REMOTE_INSTALLATION_MISSING_SENTINEL, REMOTE_INSTALLATION_MISSING_EXIT_CODE } from './RemoteBootstrap';
import { RemoteInstallationCache } from './RemoteInstallationCache';
import { AgentRpcClient, AgentRemoteError } from './AgentRpcClient';
import { AgentSessionCache, PendingAgentRun, PendingAgentControl } from './AgentSessionCache';
export interface AgentView {
  taskId: string; connected: boolean; busy: boolean; status: string; error: string; accountId: string; modelId: string; thinkingLevel: string;
  /** Host/transport/setup failure only; run failures belong to their transcript turn. */
  connectionError?: string;
  snapshot?: AgentSnapshot; acceptedEditEntryId?: string; acceptedPrompt?: string; sshState: SshConnectionState; tools: string[]; capabilities: string[];
  queue: AgentQueuedMessage[]; usage?: AgentUsage; activity?: AgentActivity; forkDraft?: string;
  /** Public lifecycle flags; never infer these from translated status/error strings. */
  synchronizing?: boolean; pendingOperation?: boolean; paused?: boolean;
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
  acceptedEditEntryId?: string;
  forkDraft?: string;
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
  capabilities: string[] = [];
  channel?: SshExecChannel;
  rpc?: AgentRpcClient;
  connecting?: Promise<void>;
  cancelConnecting?: () => void;
  resuming?: Promise<void>;
  synchronizing: boolean = false;
  stateUncertain: boolean = false;
  restoring: boolean = false;
  restorationEvents: AgentEvent[] = [];
  restorationBytes: number = 0;
  restorationError: string = '';
}
export class AgentRuntime {
  private requireMembership: () => void = (): void => {};
  setMembershipPolicy(policy: () => void): void { this.requireMembership = policy; }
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
        session.forkDraft = saved.forkDraft;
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
    return { taskId, connected: session.connected, busy: session.busy || session.sending, status: session.status,
      error: session.error || session.snapshot?.lastError?.message || '', connectionError: session.error,
      accountId: session.accountId, modelId: session.modelId, thinkingLevel: session.thinkingLevel, acceptedEditEntryId: session.acceptedEditEntryId, acceptedPrompt: session.acceptedPrompt || undefined, snapshot: session.snapshot, sshState: session.sshState, tools: session.tools, capabilities: session.capabilities.slice(),
      queue: this.queueView(session), usage: session.snapshot?.usage, activity: session.snapshot?.activity, forkDraft: session.forkDraft,
      synchronizing: session.restoring || session.synchronizing || session.stateUncertain,
      pendingOperation: this.hasPendingOperation(session), paused: session.backgroundPaused };
  }
  private hasPendingOperation(session: ManagedAgent): boolean {
    try { const record = this.cache.get(session.taskId); return !!(record.pending || record.control || record.fork); }
    catch (_) { return true; /* An unreadable operation journal is not evidence of an idle session. */ }
  }
  private queueView(session: ManagedAgent): AgentQueuedMessage[] {
    const queue = copyAgentQueue(session.snapshot?.queue);
    try {
      const pending = this.cache.get(session.taskId).control;
      if (pending?.kind === 'queue' && !queue.some((entry: AgentQueuedMessage) => entry.requestId === pending.requestId))
        queue.push({ requestId: pending.requestId, runId: pending.runId ?? '', mode: pending.mode ?? 'followUp',
          prompt: pending.prompt, images: pending.images?.map((image: AgentImageInput): AgentImageInput => ({ path: image.path, mimeType: image.mimeType })), status: session.sending ? 'sending' : 'unknown', error: session.sending ? undefined : '发送结果待确认，请重连同步' });
    } catch (_) {}
    return queue;
  }
  subscribe(listener: AgentViewListener): void { this.listeners.add(listener); }
  unsubscribe(listener: AgentViewListener): void { this.listeners.delete(listener); }
  private publish(session: ManagedAgent): void {
    const view = this.view(session.taskId); session.acceptedPrompt = ''; session.acceptedEditEntryId = undefined; this.listeners.forEach((listener: AgentViewListener) => listener(view));
  }
  isEnabled(taskId: string): boolean { try { return this.cache.get(taskId).enabled; } catch (_) { return false; } }
  cancelTitle(taskId: string): void {
    const session = this.sessions.get(taskId);
    if (session?.connected && session.rpc && session.capabilities.includes('session.title'))
      session.rpc.request('session.title.cancel', { sessionId: taskId }).catch(() => {});
  }
  async syncTitle(task: TaskSession): Promise<void> {
    const session = this.sessions.get(task.id);
    if (!session?.connected || !session.rpc || !session.capabilities.includes('session.title') || sessionDeletionPending(task.id)) return;
    await session.rpc.request('session.title.set', { sessionId: task.id, title: task.title, titleRevision: task.titleRevision ?? 0 });
  }
  async generateTitle(task: TaskSession): Promise<string | null> {
    const session = this.sessions.get(task.id);
    if (!session?.connected || !session.rpc || !session.capabilities.includes('session.title')) throw new Error('请先连接支持自动命名的远程 Agent');
    if (session.busy || session.sending || session.snapshot?.activeRunId || sessionDeletionPending(task.id)) throw new Error('请等当前回复完成后生成标题');
    const generation = session.generation; const rpc = session.rpc;
    const account = (await AgentAccountRuntime.store().list()).find((item: AgentAccountInfo) => item.id === session.accountId);
    if (!account) throw new Error('请先选择模型服务');
    let credential: AgentCredential | undefined;
    try {
      credential = await this.connectionCredential(session, account);
      if (session.generation !== generation || session.rpc !== rpc || session.snapshot?.activeRunId) return null;
      const result = await rpc.request('session.title.generate', { sessionId: task.id,
        model: { provider: account.provider, modelId: agentSessionModelId(account, session.modelId), baseUrl: account.baseUrl, config: account.config }, credential }, 25000);
      return session.generation === generation && session.rpc === rpc ? result.title ?? null : null;
    } finally { if (credential) credential.apiKey = ''; }
  }
  async selectModel(taskId: string, accountId: string, modelId: string, thinkingLevel?: string): Promise<void> {
    const session = this.session(taskId);
    if (session.busy || session.sending || session.snapshot?.activeRunId) throw new Error('当前任务执行中，请结束后再切换模型');
    session.busy = true; this.publish(session);
    try {
      const account = (await AgentAccountRuntime.store().list()).find((item: AgentAccountInfo) => item.id === accountId);
      if (!account) throw new Error('该供应商配置已移除，请重新配置或选择其他模型');
      if (!validAgentProvider(account.provider)) throw new Error('此模型供应商暂不支持，请在设置中选择国内供应商');
      if (!agentAccountModels(account).some((item) => item.id === modelId)) throw new Error('该供应商不支持此模型，请重新选择');
      if (thinkingLevel !== undefined && !agentThinkingLevels(account.provider, modelId).includes(thinkingLevel))
        throw new Error('此模型不支持所选推理强度');
      const level = agentModelThinkingLevel(account.provider, modelId, thinkingLevel ?? session.thinkingLevel);
      const record = this.cache.get(taskId);
      if (record.control) throw new Error('请先确认或取消待处理操作，再切换模型');
      if (record.pending) {
        if (!session.connected || !session.rpc) throw new Error('请先重连，确认上次消息是否已被接受');
        const result = await session.rpc.request('run.lookup', { sessionId: taskId, requestId: record.pending.requestId });
        if (result.accepted === true) { session.acceptedEditEntryId = record.pending.replaceEntryId; session.acceptedPrompt = record.pending.preserveDraft ? '' : record.pending.prompt; }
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
    return JSON.stringify([host.id, host.hostname, host.port, host.username, task.projectDirectory ?? task.directory]);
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
        const hello = await rpc.request('hello', { protocolVersion: 3 }, 5000);
        if (hello.protocolVersion !== 3) throw new Error('远端协议不兼容');
        if (session.generation !== generation || session.rpc !== rpc) throw new Error('连接已取消');
        // A live socket does not settle an earlier event gap. Retry that read on explicit entry/foreground only.
        if (session.stateUncertain) await this.synchronize(session);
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
    if (sessionDeletionPending(task.id, task)) return Promise.reject(new Error('此会话正在删除'));
    const session = this.session(task.id); session.sourceTask = task; session.hostId = host.id;
    if (host.removed) { this.disconnect(task.id); return Promise.reject(new Error('请选择可用的真实 SSH 连接')); }
    if (!this.foregroundActive) return Promise.reject(new Error('请返回 App 后连接'));
    const target = this.target(task, host);
    this.prepareAutomaticTarget(session, this.automaticTarget(task, host));
    try {
      const record = this.cache.get(task.id);
      const pending = record.pending ?? record.control ?? record.fork;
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
      await this.restoreFork(session, task);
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
        if (lookup.accepted) { session.acceptedEditEntryId = pending.pending.replaceEntryId; session.acceptedPrompt = pending.pending.preserveDraft ? '' : pending.pending.prompt; pending.pending = undefined; this.cache.put(pending); }
      }
      await this.reconcileControl(session);
      if (session.generation !== generation) throw new Error('连接已取消');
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
    const hello = await this.attachedRequest(session, 'hello', { protocolVersion: 3 });
    this.timing(generation, 'agent-hello', Date.now() - helloStarted);
    if (session.generation !== generation) throw new Error('连接已取消');
    if (hello.protocolVersion !== 3) throw new Error('远端协议不兼容');
    if (hello.version !== installation.version || hello.runtimeSha256 !== installation.sha256) {
      if (!allowUpgrade) throw new Error('远端升级未完成，请结束任务后重试');
      await rpc.request('server.shutdownIfIdle', {});
      if (session.generation !== generation) throw new Error('连接已取消');
      session.rpc = undefined; rpc.close(); channel.close();
      await new Promise<void>((resolve) => setTimeout(resolve, 300));
      return await this.attach(session, host, installation, false, generation);
    }
    if (!Array.isArray(hello.capabilities) || !hello.capabilities.includes('sessions.resume'))
      throw new Error('远端 Agent 缺少 sessions.resume 能力，请更新远端组件后重试');
    session.capabilities = hello.capabilities.filter((value: string) => typeof value === 'string' && value.length <= 100).slice(0, 100);
  }
  private validSnapshot(snapshot: AgentSnapshot): boolean {
    if (!snapshot || typeof snapshot.sessionId !== 'string' || typeof snapshot.cwd !== 'string' ||
      typeof snapshot.projectId !== 'string' || typeof snapshot.title !== 'string' ||
      (snapshot.titleRevision !== undefined && (!Number.isSafeInteger(snapshot.titleRevision) || snapshot.titleRevision < 0)) ||
      !['idle', 'running', 'failed', 'interrupted'].includes(snapshot.status) ||
      !Number.isSafeInteger(snapshot.latestSeq) || snapshot.latestSeq < 0 || typeof snapshot.updatedAt !== 'string' ||
      !Array.isArray(snapshot.messages) || !validAgentQueue(snapshot.queue) || !validAgentUsage(snapshot.usage) ||
      !validAgentWorkspace(snapshot.workspace) || !validAgentActivity(snapshot.activity) || !validAgentHistory(snapshot.history)) return false;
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
    session.snapshot = session.snapshot ? mergeAgentHistory(session.snapshot, snapshot, 'refresh') : snapshot;
    session.stateUncertain = false;
    session.status = this.statusLabel(snapshot); session.error = '';
  }
  async loadHistory(taskId: string, direction: 'before' | 'after' | 'latest' | 'around', entryId?: string): Promise<void> {
    const session = this.session(taskId);
    if (!session.connected || !session.rpc || !session.snapshot) throw new Error('请先连接会话');
    if (session.restoring || session.synchronizing) throw new Error('正在同步会话，请稍后重试');
    const cursor = direction === 'before' ? session.snapshot.history?.before : direction === 'after' ? session.snapshot.history?.after : undefined;
    if (direction === 'around' && (!entryId || !/^[A-Za-z0-9_-]{1,100}$/.test(entryId))) throw new Error('对话位置无效');
    if (direction !== 'latest' && direction !== 'around' && !cursor) return;
    const generation = session.generation, rpc = session.rpc;
    session.restoring = true; session.restorationEvents = []; session.restorationBytes = 0; session.restorationError = '';
    try {
      const params: AgentParams = { sessionId: taskId, before: direction === 'before' ? cursor : undefined,
        after: direction === 'after' ? cursor : undefined, around: direction === 'around' ? entryId : undefined };
      const result = await rpc.request('session.history', params);
      if (session.generation !== generation || session.rpc !== rpc) throw new Error('会话连接已变化，请重试');
      if (!result.snapshot || session.restorationError) throw new Error(session.restorationError || '远端历史页面无效');
      if (!this.validSnapshot(result.snapshot) || result.snapshot.sessionId !== taskId || result.snapshot.latestSeq < session.snapshot!.latestSeq)
        throw new Error('远端历史页面无效，请重新连接会话');
      const merged = mergeAgentHistory(session.snapshot!, result.snapshot, direction);
      session.snapshot = merged; session.stateUncertain = false;
      session.status = this.statusLabel(merged); session.error = '';
    } finally {
      if (session.generation === generation && session.rpc === rpc) {
        session.restoring = false;
        const events = session.restorationEvents; session.restorationEvents = []; session.restorationBytes = 0;
        events.forEach((event: AgentEvent) => this.onEvent(session, event));
        this.publish(session);
      }
    }
  }
  async readNavigation(taskId: string): Promise<AgentNavigation> {
    const session = this.session(taskId), rpc = session.rpc, generation = session.generation;
    if (!session.connected || !rpc) throw new Error('请先连接会话');
    // Native history can grow between directory pages. Restart a changed revision without mixing its entries.
    for (let attempt = 0; attempt < 3; attempt++) {
      const entries: AgentNavigationEntry[] = [], ids = new Set<string>();
      let revision: string = '', total = -1, offset = 0, lastIndex = -1;
      try {
        while (true) {
          const result: AgentResult = await rpc.request('session.navigation', { sessionId: taskId, offset, limit: 400, revision: revision || undefined });
          if (session.generation !== generation || session.rpc !== rpc) throw new Error('会话连接已变化，请重试');
          const response: AgentNavigation | undefined = result.navigation;
          if (!validAgentNavigation(response, offset) || (revision.length > 0 && (response!.revision !== revision || response!.total !== total)))
            throw new Error('对话目录响应无效');
          const page: AgentNavigation = response as AgentNavigation;
          revision = page.revision; total = page.total;
          for (const entry of page.anchors) {
            if (ids.has(entry.piEntryId) || entry.messageIndex <= lastIndex) throw new Error('对话目录位置无效');
            ids.add(entry.piEntryId); lastIndex = entry.messageIndex; entries.push(entry);
          }
          offset = page.nextOffset;
          if (!page.hasMore) return { revision, total, anchors: entries, nextOffset: offset, hasMore: false };
        }
      } catch (error) {
        const failure = error as Error;
        if (!(failure instanceof AgentRemoteError) || failure.code !== 'HISTORY_CHANGED' || attempt === 2) throw failure;
      }
    }
    throw new Error('会话正在变化，请稍后重试');
  }
  async readDetail(taskId: string, detailRef: string, field: string, offset: number): Promise<AgentDetail> {
    const session = this.session(taskId), rpc = session.rpc, generation = session.generation;
    if (!session.connected || !rpc) throw new Error('请先连接会话');
    const result = await rpc.request('session.detail', { sessionId: taskId, detailRef, field, offset });
    if (session.generation !== generation || session.rpc !== rpc) throw new Error('会话连接已变化，请重试');
    if (!result.detail || result.detail.detailRef !== detailRef || result.detail.field !== field ||
      typeof result.detail.text !== 'string' || !Number.isSafeInteger(result.detail.nextOffset) ||
      result.detail.nextOffset !== offset + result.detail.text.length || typeof result.detail.hasMore !== 'boolean' ||
      (result.detail.hasMore && result.detail.nextOffset === offset) || !validAgentToolDiff(result.detail.diff) ||
      (result.detail.mimeType !== undefined && !/^image\/(png|jpeg|gif|webp)$/.test(result.detail.mimeType))) throw new Error('内容响应无效');
    return result.detail;
  }
  async readChanges(taskId: string, turnId?: string, path?: string): Promise<AgentTurnChanges> {
    const session = this.session(taskId), rpc = session.rpc, generation = session.generation;
    if (!session.connected || !rpc) throw new Error('请先连接会话');
    const files: AgentFileChange[] = [];
    let selected = turnId;
    while (true) {
      const result = await rpc.request('session.changes', { sessionId: taskId, turnId: selected, path, offset: files.length, limit: 400 });
      if (session.generation !== generation || session.rpc !== rpc) throw new Error('会话连接已变化，请重试');
      const changes = result.changes;
      if (!changes || !validAgentTurnChanges(changes) || selected && changes.turnId !== selected ||
        path && changes.state === 'completed' && changes.path !== path) throw new Error('本轮差异响应无效');
      if (path || changes.state !== 'completed') return changes;
      selected = changes.turnId;
      if (changes.nextOffset !== files.length + changes.files.length || changes.hasMore !== (changes.nextOffset < changes.fileCount) ||
        changes.hasMore && changes.files.length === 0) throw new Error('本轮文件列表分页无效');
      files.push(...changes.files);
      if (!changes.hasMore) return { turnId: changes.turnId, root: changes.root, state: changes.state, fileCount: changes.fileCount,
        files, nextOffset: files.length, hasMore: false };
    }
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
          session.acceptedEditEntryId = local.pending.replaceEntryId; session.acceptedPrompt = local.pending.preserveDraft ? '' : local.pending.prompt; local.pending = undefined; this.cache.put(local);
        }
      }
      if (event.type === 'session.queue' || event.type === 'message.user' || event.type === 'run.started') {
        const local = this.cache.get(session.taskId);
        const pending = local.control;
        if (pending && ((pending.kind !== 'queue' && event.type === 'run.started' && event.data.requestId === pending.requestId) ||
          (pending.kind === 'queue' && (event.data.requestId === pending.requestId ||
            session.snapshot.queue?.some((entry: AgentQueuedMessage) => entry.requestId === pending.requestId))))) {
          if (pending.kind === 'queue') session.acceptedPrompt = pending.prompt;
          local.control = undefined; this.cache.put(local);
        }
      }
      session.status = this.statusLabel(session.snapshot);
      session.error = '';
      if (event.type === 'tool.started') session.tools = session.tools.concat(['正在执行 ' + (event.data.toolName ?? '工具')]).slice(-12);
      if (event.type === 'tool.completed') session.tools = session.tools.concat([(event.data.isError ? '失败：' : '完成：') +
        (event.data.toolName ?? '工具') + '\n' + (event.data.text ?? '').slice(-3000)]).slice(-12);
      this.publish(session);
    } catch (_) { this.synchronize(session); }
  }
  /** Read current state without connecting, replaying sends, changing selection or marking replies read. */
  async refreshStatus(taskId: string): Promise<boolean> {
    const session = this.sessions.get(taskId);
    if (!session?.connected || !session.rpc || session.synchronizing || session.restoring) return false;
    const generation = session.generation; const rpc = session.rpc;
    try {
      const result = await rpc.request('session.subscribe', { sessionId: taskId }, 8000);
      if (session.generation !== generation || session.rpc !== rpc || !session.connected || !result.snapshot) return false;
      this.acceptSnapshot(session, result.snapshot); this.publish(session); return true;
    } catch (_) {
      if (session.generation === generation && session.rpc === rpc) { session.stateUncertain = true; this.publish(session); }
      return false;
    }
  }
  private async synchronize(session: ManagedAgent): Promise<void> {
    if (!session.rpc || session.synchronizing) return;
    session.synchronizing = true; session.stateUncertain = true;
    const generation = session.generation; const rpc = session.rpc;
    this.publish(session);
    try {
      if (session.generation !== generation || session.rpc !== rpc) return;
      const result = await rpc.request('session.subscribe', { sessionId: session.taskId });
      if (session.generation === generation && result.snapshot) this.acceptSnapshot(session, result.snapshot);
    } catch (error) { if (session.generation === generation) session.error = (error as Error).message; }
    finally { if (session.generation === generation) { session.synchronizing = false; this.publish(session); } }
  }
  /** Stable request ID allows a coordinator to recover an uncertain send without duplicating the prompt. */
  async delegate(task: TaskSession, host: HostProfile, requestId: string, onSubmit: () => void = (): void => {}): Promise<string> {
    await this.connect(task,host);
    const session=this.session(task.id);
    const lookup=await session.rpc!.request('run.lookup',{sessionId:task.id,requestId});
    if(lookup.accepted&&lookup.runId){onSubmit();return lookup.runId;}
    if(session.snapshot?.activeRunId)throw new AgentRemoteError('RUN_ACTIVE','目标会话正在运行，请等待完成；未中断原任务');
    await this.send(task,host,true,requestId,onSubmit);
    const accepted=await session.rpc!.request('run.lookup',{sessionId:task.id,requestId});
    if(!accepted.accepted||!accepted.runId)throw new Error('委派结果未确认，请通过 jobId 查询');
    return accepted.runId;
  }
  async continueTask(task: TaskSession, host: HostProfile): Promise<void> {
    await this.connect(task, host); const session = this.session(task.id);
    if (!session.snapshot || !['failed', 'interrupted'].includes(session.snapshot.status)) throw new Error('当前没有可继续的中断任务');
    await this.send(task, host, true);
  }
  async send(task: TaskSession, host: HostProfile, preserveDraft: boolean = false, delegatedRequestId?: string, onSubmit?: () => void, replaceEntryId?: string): Promise<void> {
    const session = this.session(task.id);
    if (session.busy || session.sending) throw new Error('正在准备连接，请稍候');
    if (preserveDraft) {
      const record = this.cache.get(task.id);
      if (record.pending || record.control || record.fork || session.snapshot?.activeRunId) throw new Error('目标会话有运行中或待确认操作，请先处理');
    }
    session.sending = true; session.error = ''; this.publish(session);
    let credential: AgentCredential | undefined = undefined; let requestSent = false; let pendingCreated = false; let operationGeneration = session.generation;
    const foregroundEpoch = this.foregroundEpoch;
    try {
      const before = this.cache.get(task.id);
      if (before.control) throw new Error('请先重连确认或取消待处理操作，再发送新消息');
      if (before.fork) throw new Error('正在恢复分支上下文，请先重连后发送');
      const prompt = before.pending ? before.pending.prompt : attachmentPrompt(task.draft, task.attachments, attachmentTarget(host, task.directory));
      const images = before.pending ? before.pending.images : attachmentImageInputs(task.attachments, attachmentTarget(host, task.directory));
      if (!prompt) return;
      if (!before.pending) this.requireMembership();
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
          session.acceptedEditEntryId = local.pending.replaceEntryId; session.acceptedPrompt = local.pending.preserveDraft ? '' : local.pending.prompt; local.pending = undefined; this.cache.put(local); return;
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
      if (!local.pending && !agentAccountModels(account).some((item) => item.id === model.modelId))
        throw new Error('所选模型不在当前支持目录中，请在聊天中重新选择');
      if (local.pending && (local.pending.model.provider !== account.provider || local.pending.model.baseUrl !== account.baseUrl ||
        JSON.stringify(local.pending.model.config) !== JSON.stringify(account.config))) throw new Error('待确认消息的模型配置已变更，请先恢复原配置后重试');
      if (images?.length) {
        this.requireCapability(session, 'input.images');
        if (agentProviderModels(model.provider as AgentProvider).find((item) => item.id === model.modelId)?.supportsImages === false)
          throw new Error('当前模型不支持图片识别，请选择支持图片的模型后发送');
      }
      if (replaceEntryId) this.requireCapability(session, 'session.edit');
      pendingCreated = local.pending === undefined;
      const pending: PendingAgentRun = local.pending ?? { requestId: delegatedRequestId ?? 'run-' + Date.now() + '-' + Math.floor(Math.random() * 100000000),
        replaceEntryId, preserveDraft: preserveDraft || undefined, prompt, images: images?.length ? images : undefined, accountId: account.id, model, target: this.target(task, host) };
      local.enabled = true; local.accountId = account.id; local.modelId = model.modelId; local.thinkingLevel = model.thinkingLevel; local.pending = pending; this.cache.put(local);
      session.accountId = account.id; session.modelId = model.modelId; session.thinkingLevel = model.thinkingLevel ?? '';
      credential = await this.connectionCredential(session, account);
      if (session.generation !== operationGeneration || foregroundEpoch !== this.foregroundEpoch || !this.foregroundActive)
        throw new Error('连接已取消');
      if (!session.connected || !session.rpc) throw new Error('连接已断开，请重连后重试发送');
      onSubmit?.(); requestSent = true;
      const result = await session.rpc.request('run.start', { sessionId: task.id, requestId: pending.requestId,
        replaceEntryId: pending.replaceEntryId, prompt: pending.prompt, images: pending.images, model: pending.model, credential });
      if (!result.accepted) throw new Error('远端尚未接受消息');
      local.pending = undefined; this.cache.put(local);
      session.acceptedEditEntryId = pending.replaceEntryId; session.acceptedPrompt = pending.preserveDraft ? '' : pending.prompt;
    } catch (error) {
      const rejected = requestSent && error instanceof AgentRemoteError &&
        ['INVALID_ARGUMENT', 'INVALID_MODEL', 'INVALID_CREDENTIAL', 'CREDENTIAL_EXPIRED', 'SDK_MISSING', 'SESSION_NOT_FOUND',
          'EDIT_CONFLICT', 'RUN_ACTIVE', 'CAPACITY_EXCEEDED', 'WORKSPACE_BUSY', 'STATE_LIMIT', 'UNSUPPORTED', 'INVALID_IMAGE', 'INVALID_IMAGES', 'IMAGE_NOT_SUPPORTED', 'IMAGE_MODEL_UNSUPPORTED'].includes((error as AgentRemoteError).code);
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
      throw error as Error;
    } finally { if (credential) credential.apiKey = '';  session.sending = false; this.publish(session); }
  }
  private async connectionCredential(session: ManagedAgent, account: AgentAccountInfo): Promise<AgentCredential> {
    if (!session.hostId) throw new Error('远端机器尚未确定，请重新连接');
    if (account.authType === 'oauth') this.requireCapability(session, 'credentials.oauth.' + account.provider);
    return AgentAccountRuntime.credentialForConnection(account.id, session.hostId);
  }
  async resources(taskId: string): Promise<AgentResource[]> {
    const session = this.session(taskId); this.requireCapability(session, 'session.resources');
    const rpc = session.rpc; const generation = session.generation;
    const result = await rpc!.request('session.resources', { sessionId: taskId });
    if (session.rpc !== rpc || session.generation !== generation || !session.connected) throw new Error('连接已改变，请重新加载命令');
    if (!validAgentResources(result.resources)) throw new Error('远端命令列表格式无效，请更新远端组件');
    return result.resources!.map((item: AgentResource): AgentResource => ({ id: item.id, kind: item.kind,
      name: item.name, description: item.description, path: item.path, command: item.command }));
  }

  private requireCapability(session: ManagedAgent, capability: string): void {
    if (!session.connected || !session.rpc) throw new Error('请先重连以确认远端任务状态');
    if (!session.capabilities.includes(capability)) throw new Error('远端暂不支持此能力，请更新远端组件后重试');
  }
  private async reconcileControl(session: ManagedAgent): Promise<boolean> {
    const pending = this.cache.get(session.taskId).control;
    if (!pending) return false;
    const generation = session.generation; const rpc = session.rpc;
    if (!rpc) throw new Error('请先重连确认待处理操作');
    const result = await rpc.request('run.lookup', { sessionId: session.taskId, requestId: pending.requestId });
    if (session.generation !== generation || session.rpc !== rpc) throw new Error('连接已取消');
    if (result.accepted !== true && result.accepted !== false) throw new Error('远端未能确认待处理操作');
    if (!result.accepted) return false;
    const record = this.cache.get(session.taskId);
    if (record.control?.requestId === pending.requestId) {
      record.control = undefined; this.cache.put(record);
      if (pending.kind === 'queue') session.acceptedPrompt = pending.prompt;
    }
    return true;
  }
  private clearControl(taskId: string, requestId: string): void {
    const record = this.cache.get(taskId);
    if (record.control?.requestId === requestId) { record.control = undefined; this.cache.put(record); }
  }
  private rejectedControl(error: Error): boolean {
    return error instanceof AgentRemoteError && ['INVALID_ARGUMENT', 'INVALID_MODEL', 'INVALID_CREDENTIAL', 'CREDENTIAL_EXPIRED', 'SDK_MISSING',
      'SESSION_NOT_FOUND', 'RUN_ACTIVE', 'RUN_NOT_ACTIVE', 'RUN_NOT_FOUND', 'RUN_MISMATCH', 'CAPACITY_EXCEEDED',
      'QUEUE_FULL', 'QUEUE_LIMIT', 'RUN_CONFLICT', 'WORKSPACE_BUSY', 'STATE_LIMIT', 'UNSUPPORTED', 'INVALID_IMAGE', 'INVALID_IMAGES', 'IMAGE_NOT_SUPPORTED', 'IMAGE_MODEL_UNSUPPORTED'].includes((error as AgentRemoteError).code);
  }
  async enqueue(task: TaskSession, host: HostProfile, mode: AgentQueueMode): Promise<void> {
    const session = this.session(task.id);
    this.requireCapability(session, 'runs.queue');
    if (session.target !== this.target(task, host)) throw new Error('当前连接已变更，请先重连');
    if (session.busy || session.sending) throw new Error('正在处理上一项操作，请稍候');
    if (mode !== 'steer' && mode !== 'followUp') throw new Error('请选择补充指导或后续执行');
    session.sending = true; session.error = ''; this.publish(session);
    const generation = session.generation; const rpc = session.rpc!;
    let requestId = ''; let sent = false; let created = false;
    try {
      let record = this.cache.get(task.id);
      if (record.pending || record.fork || (record.control && record.control.kind !== 'queue'))
        throw new Error('请先确认上一项待处理操作');
      if (record.control && await this.reconcileControl(session)) { await this.synchronize(session); return; }
      record = this.cache.get(task.id);
      const prompt = record.control?.prompt ?? attachmentPrompt(task.draft, task.attachments, attachmentTarget(host, task.directory));
      const images = record.control ? record.control.images : attachmentImageInputs(task.attachments, attachmentTarget(host, task.directory));
      if (images?.length) this.requireCapability(session, 'input.images');
      if (!prompt.trim()) return;
      if (!record.control) this.requireMembership();
      const runId = session.snapshot?.activeRunId;
      if (!runId) throw new Error('当前任务已结束，请直接发送消息');
      if (record.control && (record.control.target !== session.target || record.control.runId !== runId))
        throw new Error('待确认消息属于之前的任务，请先取消后重新发送');
      created = !record.control;
      const pending: PendingAgentControl = record.control ?? { requestId: 'queue-' + Date.now() + '-' + Math.floor(Math.random() * 100000000),
        kind: 'queue', target: session.target, runId, prompt, mode, images: images?.length ? images : undefined };
      requestId = pending.requestId; record.control = pending; this.cache.put(record); this.publish(session);
      if (session.generation !== generation || session.rpc !== rpc || !session.connected) throw new Error('连接已取消');
      sent = true;
      const result = await rpc.request('run.enqueue', { sessionId: task.id, runId: pending.runId, requestId,
        prompt: pending.prompt, mode: pending.mode, images: pending.images });
      if (session.generation !== generation || session.rpc !== rpc) throw new Error('连接已取消');
      if (result.accepted !== true) throw new Error('远端未能确认消息是否已加入队列');
      const stillPending = this.cache.get(task.id).control?.requestId === requestId;
      this.clearControl(task.id, requestId);
      if (stillPending) session.acceptedPrompt = pending.prompt;
      await this.synchronize(session);
    } catch (error) {
      // A sequenced queue event can confirm acceptance before a transport loses the RPC reply.
      if (sent && requestId && session.generation === generation &&
        this.cache.get(task.id).control?.requestId !== requestId) return;
      if (requestId && ((created && !sent) || this.rejectedControl(error as Error))) this.clearControl(task.id, requestId);
      if (session.generation === generation) session.error = (error as Error).message;
      throw new Error((error as Error).message);
    } finally { session.sending = false; this.publish(session); }
  }
  async cancelQueued(taskId: string, requestId: string): Promise<void> {
    const session = this.session(taskId); this.requireCapability(session, 'runs.queue');
    if (session.busy || session.sending) throw new Error('正在处理上一项操作，请稍候');
    const record = this.cache.get(taskId); const pending = record.control;
    const entry = session.snapshot?.queue?.find((item: AgentQueuedMessage) => item.requestId === requestId);
    if ((!pending || pending.kind !== 'queue' || pending.requestId !== requestId) && (!entry || entry.status !== 'queued'))
      throw new Error('该消息已处理，请刷新后查看');
    const generation = session.generation; const rpc = session.rpc!;
    session.sending = true; this.publish(session);
    try {
      if (pending?.requestId === requestId) {
        const accepted = await this.reconcileControl(session);
        if (!accepted) { this.clearControl(taskId, requestId); return; }
      }
      const result = await rpc.request('run.queueCancel', { sessionId: taskId, runId: entry?.runId ?? pending?.runId, requestId });
      if (session.generation !== generation || session.rpc !== rpc) throw new Error('连接已取消');
      if (result.requested !== true) throw new Error('远端未能确认取消结果，请重连同步');
      await this.synchronize(session);
    } finally { session.sending = false; this.publish(session); }
  }
  async workspaceRequest(taskId: string, method: string, params: AgentParams = {}): Promise<AgentResult> {
    if (!['workspace.inspect', 'workspace.previewGit', 'workspace.initializeGit', 'workspace.configure'].includes(method))
      throw new Error('工作区操作无效');
    const session = this.session(taskId); this.requireCapability(session, 'workspace.worktree');
    if (session.busy || session.sending || session.snapshot?.activeRunId) throw new Error('请等待当前任务结束');
    const generation = session.generation, rpc = session.rpc!;
    session.busy = true; this.publish(session);
    try {
      params.sessionId = taskId;
      const result = await rpc.request(method, params);
      if (session.generation !== generation || session.rpc !== rpc) throw new Error('连接已变化，请重连确认工作区状态');
      if (result.snapshot) this.acceptSnapshot(session, result.snapshot);
      return result;
    } finally { if (session.generation === generation) { session.busy = false; this.publish(session); } }
  }
  async compact(taskId: string): Promise<void> { return this.controlRun(taskId, 'compact'); }
  async workspaceAction(taskId: string, kind: 'integrate' | 'revert'): Promise<void> { return this.controlRun(taskId, kind); }
  private async controlRun(taskId: string, kind: 'compact' | 'integrate' | 'revert'): Promise<void> {
    const session = this.session(taskId); this.requireCapability(session, kind === 'compact' ? 'session.compact' : 'workspace.worktree');
    if (session.busy || session.sending || session.snapshot?.activeRunId) throw new Error('请在当前任务结束后整理上下文');
    session.busy = true; session.error = ''; this.publish(session);
    const generation = session.generation; const rpc = session.rpc!;
    let credential: AgentCredential | undefined = undefined; let sent = false; let requestId = ''; let created = false;
    try {
      let record = this.cache.get(taskId);
      if (record.pending || record.fork || (record.control && record.control.kind !== kind))
        throw new Error('请先确认上一项待处理操作');
      if (record.control && await this.reconcileControl(session)) { await this.synchronize(session); return; }
      record = this.cache.get(taskId);
      if (!record.control) this.requireMembership();
      const accounts = await AgentAccountRuntime.store().list();
      const selectedId = session.accountId || accounts.find((item: AgentAccountInfo) => validAgentProvider(item.provider))?.id || '';
      const account = accounts.find((item: AgentAccountInfo) => item.id === selectedId);
      if (!account || !validAgentProvider(account.provider)) throw new Error('请先配置模型供应商');
      const modelId = agentSessionModelId(account, session.modelId);
      if (!agentAccountModels(account).some((item) => item.id === modelId))
        throw new Error('所选模型已不可用，请重新选择');
      const model: AgentModel = { provider: account.provider, modelId, baseUrl: account.baseUrl, config: account.config,
        thinkingLevel: agentModelThinkingLevel(account.provider, modelId, session.thinkingLevel) };
      credential = await this.connectionCredential(session, account);
      if (session.generation !== generation || session.rpc !== rpc || !session.connected) throw new Error('连接已取消');
      created = !record.control;
      const pending: PendingAgentControl = record.control ?? { requestId: kind + '-' + Date.now() + '-' + Math.floor(Math.random() * 100000000),
        kind, target: session.target, prompt: '' };
      requestId = pending.requestId; record.control = pending; this.cache.put(record);
      sent = true;
      const result = await rpc.request(kind === 'compact' ? 'session.compact' : 'workspace.' + kind, { sessionId: taskId, requestId, model, credential });
      if (session.generation !== generation || session.rpc !== rpc) throw new Error('连接已取消');
      if (result.accepted !== true) throw new Error('远端未能确认操作是否开始，请重连同步');
      this.clearControl(taskId, requestId); await this.synchronize(session);
    } catch (error) {
      // run.started is authoritative even when its acceptance reply was lost.
      if (sent && requestId && session.generation === generation &&
        this.cache.get(taskId).control?.requestId !== requestId) return;
      if (requestId && ((created && !sent) || this.rejectedControl(error as Error))) this.clearControl(taskId, requestId);
      if (session.generation === generation) session.error = (error as Error).message;
      throw new Error((error as Error).message);
    } finally { if (credential) credential.apiKey = '';  if (session.generation === generation) { session.busy = false; this.publish(session); } }
  }
  private async restoreFork(session: ManagedAgent, task: TaskSession): Promise<void> {
    const record = this.cache.get(task.id); const fork = record.fork;
    if (!fork) return;
    if (!session.capabilities.includes('session.fork')) throw new Error('远端暂不支持恢复分支，请更新远端组件');
    const generation = session.generation; const rpc = session.rpc!;
    const result = await rpc.request('session.fork', { sourceSessionId: fork.sourceSessionId, targetSessionId: task.id,
      messageId: fork.messageId, projectId: task.projectId, title: task.title });
    if (session.generation !== generation || session.rpc !== rpc) throw new Error('连接已取消');
    if (!result.snapshot || typeof result.draft !== 'string') throw new Error('远端分支上下文不完整，请重连恢复');
    this.acceptSnapshot(session, result.snapshot, true);
    record.fork = undefined; record.forkDraft = result.draft; this.cache.put(record); session.forkDraft = result.draft;
  }
  acknowledgeForkDraft(taskId: string): void {
    const record = this.cache.get(taskId);
    if (record.forkDraft !== undefined) { record.forkDraft = undefined; this.cache.put(record); }
    const session = this.session(taskId); session.forkDraft = undefined;
  }
  async fork(sourceTask: TaskSession, host: HostProfile, messageId: string, targetTask: TaskSession): Promise<string> {
    const source = this.session(sourceTask.id); this.requireCapability(source, 'session.fork');
    if (source.busy || source.sending || source.snapshot?.activeRunId) throw new Error('请在当前任务结束后创建分支');
    if (sourceTask.id === targetTask.id || sourceTask.projectId !== targetTask.projectId ||
      sourceTask.directory !== targetTask.directory || source.target !== this.target(sourceTask, host))
      throw new Error('会话分支必须保留当前项目和工作目录');
    const message = source.snapshot?.messages.find((item) => item.id === messageId && item.role === 'user');
    if (!message) throw new Error('该用户消息已不存在，请刷新后重试');
    const canonicalMessageId = message.piEntryId ? 'pi-' + message.piEntryId : messageId;
    const sourceRecord = this.cache.get(sourceTask.id);
    if (sourceRecord.pending || sourceRecord.control || sourceRecord.fork) throw new Error('请先确认上一项待处理操作');
    const target = this.session(targetTask.id); const record = this.cache.get(targetTask.id);
    if (record.enabled && (!record.fork || record.fork.sourceSessionId !== sourceTask.id || record.fork.messageId !== canonicalMessageId))
      throw new Error('目标会话已存在，请恢复已有分支');
    record.enabled = true; record.accountId = source.accountId; record.modelId = source.modelId || undefined;
    record.thinkingLevel = source.thinkingLevel || undefined;
    record.fork = { sourceSessionId: sourceTask.id, messageId: canonicalMessageId, target: this.target(targetTask, host) };
    this.cache.put(record);
    target.sourceTask = targetTask; target.hostId = host.id; target.target = this.target(targetTask, host);
    target.accountId = source.accountId; target.modelId = source.modelId; target.thinkingLevel = source.thinkingLevel;
    const generation = source.generation; const rpc = source.rpc!;
    source.busy = true; this.publish(source);
    try {
      const result = await rpc.request('session.fork', { sourceSessionId: sourceTask.id, targetSessionId: targetTask.id,
        messageId: canonicalMessageId, projectId: targetTask.projectId, title: targetTask.title });
      if (source.generation !== generation || source.rpc !== rpc) throw new Error('连接已取消');
      if (!result.snapshot || typeof result.draft !== 'string') throw new Error('远端分支上下文不完整，请重连恢复');
      this.acceptSnapshot(target, result.snapshot);
      record.fork = undefined; record.forkDraft = result.draft; this.cache.put(record); target.forkDraft = result.draft; this.publish(target);
      return result.draft;
    } finally { if (source.generation === generation) { source.busy = false; this.publish(source); } }
  }
  async verify(account: AgentAccountInfo, task: TaskSession | undefined): Promise<AgentAccountValidation> {
    if (!validAgentProvider(account.provider)) throw new Error('此模型供应商暂不支持，请在设置中重新选择');
    if (!agentSupportsValidation(account.provider)) throw new Error('此服务暂不提供模型列表验证；保存后可直接用于任务，不会自动发送生成请求');
    if (!task) throw new Error('请先进入一个项目会话并连接远端 Agent，再验证账号');
    const session = this.session(task.id);
    if (!session.connected || !session.rpc) throw new Error('请先连接当前项目的远端 Agent，再验证账号');
    let credential: AgentCredential | undefined = undefined;
    try {
      credential = await this.connectionCredential(session, account);
      const model: AgentModel = { provider: account.provider,
        modelId: defaultAgentModel(account.provider), baseUrl: account.baseUrl, config: account.config };
      const result = await session.rpc.request('credentials.check', { model, credential });
      // Settings verify provider access, not a particular model or its inference quota.
      return result.valid === true ? 'verified' : 'failed';
    } finally { if (credential) credential.apiKey = '';  }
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
  async deleteRemoteSession(task: TaskSession, host: HostProfile): Promise<void> {
    const record = this.cache.get(task.id); const session = this.sessions.get(task.id);
    if (session?.busy || session?.sending || session?.snapshot?.activeRunId || record.pending || record.control || record.fork)
      throw new Error('此会话仍在执行或有待确认操作，请先恢复会话并处理完成');
    this.disconnect(task.id);
    const remote = new NetworkProxyRemote(this.context, (): void => {}, 'session.delete', 'session-delete');
    try {
      const result = await remote.request(host, 'session.delete', {sessionId: task.id, projectId: task.projectId, cwd: task.directory});
      if (result.deleted !== true || result.sessionId !== task.id) throw new Error('远程未确认删除，手机记录已保留，请重试');
    } finally { remote.dispose(); }
  }
  assertCanForget(taskId: string): void {
    const record = this.cache.get(taskId);
    if (!record.enabled) return;
    const session = this.session(taskId);
    if (!session.connected || !session.snapshot) throw new Error('请先恢复并重连此会话，确认远端任务状态后再清理历史');
    if (session.busy || session.sending || session.snapshot.activeRunId || record.pending || record.control || record.fork)
      throw new Error('此会话仍有执行中或待确认的任务，请先处理完成再清理历史');
  }
  assertCanArchive(taskId: string): void {
    const record = this.cache.get(taskId); const session = this.sessions.get(taskId);
    if (session?.busy || session?.sending || session?.connecting || session?.snapshot?.activeRunId || record.pending || record.control || record.fork)
      throw new Error('此会话仍在执行或有待确认操作，请先处理完成');
  }
  eraseLocalHistory(taskId: string): void {
    this.disconnect(taskId); this.cache.remove(taskId); this.sessions.delete(taskId);
  }
  forget(taskId: string): void {
    this.disconnect(taskId); this.sessions.delete(taskId);
    // The workspace deletion is already durable; an orphan routing record must not undo it.
    try { this.cache.remove(taskId); } catch (_) {}
  }
  detachAll(): void { this.sessions.forEach((session: ManagedAgent) => this.disconnect(session.taskId)); }
}
