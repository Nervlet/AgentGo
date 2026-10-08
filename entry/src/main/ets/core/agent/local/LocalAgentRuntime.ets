import { McpService } from '../../mcp/McpService';
import { CuratedPluginRuntime } from '../../plugins/CuratedPluginRuntime';
import { LinuxSandboxRuntime } from '../../linux/LinuxSandboxRuntime';
import { McpHttp } from '../../mcp/McpHttp';
import { MachineInstructionsRuntime } from '../../instructions/MachineInstructionsRuntime';
import { resolveInstructionsTarget } from '../../instructions/MachineInstructionsModels';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { TaskSession, isGlobalTask } from '../../workspace/WorkbenchModels';
import { AgentView, AgentViewListener } from '../AgentRuntime';
import { AgentAccountInfo, agentProviderModels, agentAccountModels, agentSessionModelId, agentModelThinkingLevel } from '../AgentAccount';
import { AgentAccountRuntime } from '../AgentAccountRuntime';
import { AgentEvent, AgentEventData, AgentSnapshot, AgentModel, AgentNavigation, AgentNavigationEntry, AgentDetail } from '../AgentProtocol';
import { applyAgentEvent, validAgentMessage, validAgentHistory, validAgentNavigation, mergeAgentHistory } from '../AgentState';
import { AgentMessage } from '../AgentProtocol';
import { LocalDurableStorage } from './LocalDurableStorage';
import { LocalAgentPacket, LocalAgentCommand, LocalAgentRecord, LocalDurableView, LocalViewQuery, LocalExecutionState, LocalHistoryPatch, LocalToolExecutor, LocalToolReceipt } from './LocalAgentProtocol';
import { applyLocalHistoryPatch } from './LocalAgentProjection';
import { LocalAgentStore } from './LocalAgentStore';
import { LocalAgentHttp } from './LocalAgentHttp';
import { supportsLocalProvider } from './LocalModelPolicy';
import { localCredentialReference } from './LocalCredentialReference';
import { LocalToolScheduler } from './LocalToolScheduler';
import { localImagePreview } from './LocalImagePreview';
import { findCapabilityDefinition } from '../../application/CapabilityDefinitions';
interface LocalNamingMessage { role: string; text: string; }
class LocalNamingJob {
  taskId: string = ''; runId: string = ''; account?: AgentAccountInfo; timer: number = -1;
  resolve: (title: string | null) => void = () => {};
}
class LocalSessionAccess {
  runId: string = ''; timer: number = -1;
  resolve: (value: LocalDurableView) => void = () => {};
  reject: (error: Error) => void = () => {};
}
class LocalSession {
  record: LocalAgentRecord; busy: boolean = false; error: string = ''; stopping: boolean = false;
  toolQueue: Promise<void> = Promise.resolve();
  scheduler: LocalToolScheduler = new LocalToolScheduler();
  pausing: boolean = false;
  account?: AgentAccountInfo; publishTimer: number = -1;
  snapshot: AgentSnapshot; runId: string = '';
  execution: LocalExecutionState = { status: 'idle' };
  accessQueue: Promise<void> = Promise.resolve();
  accountId: string = ''; modelId: string = ''; thinkingLevel: string = '';
  loaded: boolean = false; loading?: Promise<void>;
  constructor(record: LocalAgentRecord, task: TaskSession) {
    this.record = record; this.loaded = !record.durableReady;
    this.snapshot = { sessionId: task.id, cwd: '', projectId: '', title: task.title, titleRevision: task.titleRevision,
      status: record.resume ? 'interrupted' : 'idle', activeRunId: null, latestSeq: 0, updatedAt: new Date().toISOString(), messages: [] };
  }
}
export class LocalAgentRuntime {
  private requireMembership: () => void = (): void => {};
  setMembershipPolicy(policy: () => void): void { this.requireMembership = policy; }
  private static current?: LocalAgentRuntime;
  private store: LocalAgentStore;
  private durable: LocalDurableStorage;
  private storageClosing: Promise<void> = Promise.resolve();
  private engineEpoch: number = 0;
  private access: Map<string, LocalSessionAccess> = new Map<string, LocalSessionAccess>();
  private imagePreviews: Map<string, Promise<AgentDetail>> = new Map<string, Promise<AgentDetail>>();
  private naming: Map<string, LocalNamingJob> = new Map<string, LocalNamingJob>();
  private sessions: Map<string, LocalSession> = new Map<string, LocalSession>();
  private listeners: Set<AgentViewListener> = new Set<AgentViewListener>();
  private sender?: (command: LocalAgentCommand) => Promise<void>;
  private engineReady: boolean = false;
  private restart?: () => void;
  private foreground: boolean = true;
  private tools?: LocalToolExecutor;
  private executable: () => boolean = (): boolean => this.foreground;
  private activity: (id: string, active: boolean) => void = () => {};
  setExecutionPolicy(executable: () => boolean, activity: (id: string, active: boolean) => void): void {this.executable=executable;this.activity=activity;}
  executionChanged(active: boolean): void {
    if(!active)this.sessions.forEach((session: LocalSession)=>this.pause(session));
    else if(this.foreground)this.resumePending();
  }
  private resumePending(): void {
    if(!this.foreground||!this.engineReady||!this.executable())return;
    this.sessions.forEach((session: LocalSession)=>{if(session.loaded&&!session.loading&&session.record.resume?.paused&&!session.busy&&!session.pausing)this.resume(session).catch(()=>{});});
  }
  private pause(session: LocalSession): void {
    const runId=session.runId;if(!runId||session.stopping||session.pausing)return;
    session.pausing=true;if(session.record.resume)session.record.resume.paused=true;
    try{this.store.save(session.record);}catch(_){session.error='后台进度保存失败';}
    this.sendCommand({kind:'pause',taskId:session.record.taskId,runId}).catch(()=>this.settlePause(session,runId));
    this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId);
    setTimeout(()=>{if(session.runId===runId)this.restart?.();},2500);
  }
  private settlePause(session: LocalSession, runId: string): void {
    if(session.runId!==runId)return;
    if(session.record.resume)session.record.resume.paused=true;
    this.event(session,runId,'run.paused',{});session.pausing=false;session.busy=false;session.stopping=false;
    try{this.store.save(session.record);}catch(_){session.error='后台进度保存失败';}
    session.loaded = false; this.publish(session); if (this.engineReady) this.restore(session);
  }
  private async resume(session: LocalSession): Promise<void> {
    if(!session.record.resume?.paused||session.busy||!this.foreground||!this.engineReady)return;
    session.busy=true;this.publish(session);
    try {
      await session.toolQueue.catch(()=>{});
      if(!session.record.resume?.paused||!this.foreground||!this.engineReady||!this.executable())return;
      const account=(await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo)=>value.id===session.accountId);
      if(!account)throw new Error('恢复任务前请重新选择模型服务');
      const credential=await AgentAccountRuntime.credentialForConnection(account.id);credential.apiKey='';
      const instructions=await MachineInstructionsRuntime.read(resolveInstructionsTarget([],'local'));
      if(!session.record.resume?.paused||!this.foreground||!this.engineReady||!this.executable())return;
      const runId='local-'+util.generateRandomUUID();session.runId=runId;session.account=account;session.error='';session.stopping=false;
      session.record.resume.paused=false;this.event(session,runId,'run.resumed',{});this.store.save(session.record);this.publish(session);
      await this.sendCommand({kind:'start',taskId:session.record.taskId,runId,resume:true,prompt:session.record.resume.prompt,requestId:session.record.resume.originRunId,replaceEntryId:session.record.resume.replaceEntryId,
        machineInstructions:instructions.content,mcpServers:await McpService.manager().list(),
        credentialReference:localCredentialReference(runId,account.provider === 'openai-codex' ? credential.accountId : undefined),selection:{provider:account.provider,modelId:session.modelId,
        thinkingLevel:session.thinkingLevel,baseUrl:account.baseUrl,config:account.config}});
    } catch(error) {
      session.error=(error as Error).message;
      const runId=session.runId;if(runId){this.event(session,runId,'run.paused',{});if(session.record.resume)session.record.resume.paused=true;this.store.save(session.record);}
    } finally {session.busy=false;this.publish(session);}
  }
  private mcpHttp: McpHttp = new McpHttp();
  private http: LocalAgentHttp = new LocalAgentHttp();
  private constructor(context: common.UIAbilityContext) { this.store = new LocalAgentStore(context); this.durable = new LocalDurableStorage(context); }
  static configure(context: common.UIAbilityContext): void { if (!LocalAgentRuntime.current) LocalAgentRuntime.current = new LocalAgentRuntime(context); }
  static manager(): LocalAgentRuntime { if (!LocalAgentRuntime.current) throw new Error('手机 Agent 尚未初始化'); return LocalAgentRuntime.current; }
  setTools(executor: LocalToolExecutor): void { this.tools = executor; }
  attach(sender: (command: LocalAgentCommand) => Promise<void>, restart: () => void): void {
    if (this.sender) this.detach();
    this.sender = sender; this.restart = restart; this.engineReady = false;
  }
  retryEngine(): void { if (!this.engineReady) this.restart?.(); }
  detach(): void {
    this.naming.forEach((job: LocalNamingJob) => this.cancelTitle(job.taskId));
    this.access.forEach((job: LocalSessionAccess) => { clearTimeout(job.timer); job.reject(new Error('手机引擎已断开，请重试')); });
    this.access.clear();
    this.imagePreviews.clear();
    this.engineReady = false; this.sender = undefined;
    this.engineEpoch += 1; this.storageClosing = this.durable.closeAll();
    this.storageClosing.catch(() => {});
    this.sessions.forEach((session: LocalSession) => { const runId=session.runId; if(runId){this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId);this.settlePause(session,runId);} this.publish(session); });
  }
  setForeground(active: boolean): void {
    this.foreground = active;
    if (!active) this.naming.forEach((job: LocalNamingJob) => this.cancelTitle(job.taskId));
    if(active){if(!this.engineReady)this.retryEngine();this.resumePending();}
    else if(!this.executable())this.executionChanged(false);
  }
  open(task: TaskSession): AgentView {
    if (!isGlobalTask(task)) throw new Error('此会话不是全局会话');
    if (!this.sessions.has(task.id)) {
      const saved = this.store.load(task.id);
      if (!saved && task.messages.length > 0) throw new Error('全局会话上下文文件缺失，已有聊天记录已保留，请新建会话');
      const record: LocalAgentRecord = saved ?? { taskId: task.id, receipts: [] };
      const session = new LocalSession(record, task); this.sessions.set(task.id, session);
      if (record.resume) { record.resume.paused = true; this.store.save(record); }
      this.restore(session);
    }
    return this.view(task.id);
  }
  restoreTasks(tasks: TaskSession[]): void {
    this.sessions.forEach((session: LocalSession)=>{const task=tasks.find((item: TaskSession)=>item.id===session.record.taskId);
      if(task?.archived&&session.record.resume?.paused)this.stop(task.id);
    });
    tasks.filter((task: TaskSession)=>isGlobalTask(task)&&!task.archived).forEach((task: TaskSession)=>{try{this.open(task);}catch(_){} });
  }
  view(taskId: string): AgentView {
    const session = this.sessions.get(taskId); const record = session?.record;
    return { taskId, connected: this.engineReady, busy: (session?.busy ?? false) || !!session?.loading,
      status: session?.loading ? '正在读取会话' : session?.stopping ? '正在停止' : session?.pausing ? '正在保存后台进度' : record?.resume?.paused ? (session?.error ? '恢复受阻，请查看原因' : this.foreground ? '正在恢复任务' : '已暂停，返回 App 后继续') : session?.runId ? (this.foreground ? '正在手机执行' : '正在后台执行') : this.engineReady ? '手机 Agent 已就绪' : '正在准备手机 Agent',
      error: session?.error || session?.snapshot.lastError?.message || '', connectionError: session?.error ?? '',
      accountId: session?.accountId ?? '', modelId: session?.modelId ?? '', thinkingLevel: session?.thinkingLevel ?? '',
      snapshot: session && (session.loaded || session.snapshot.messages.length > 0) ? session.snapshot : undefined, tools: [], capabilities: ['app.tools', 'session.edit'], queue: [],
      paused: session?.pausing === true || record?.resume?.paused === true,
      sshState: { phase: 'idle', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 } };
  }
  subscribe(listener: AgentViewListener): void { this.listeners.add(listener); }
  unsubscribe(listener: AgentViewListener): void { this.listeners.delete(listener); }
  private publish(session: LocalSession, acceptedPrompt: string = '', acceptedEditEntryId?: string): void {
    if (session.publishTimer !== -1) { clearTimeout(session.publishTimer); session.publishTimer = -1; }
    this.activity(session.record.taskId,session.busy||!!session.runId);
    const view = this.view(session.record.taskId); view.acceptedEditEntryId = acceptedEditEntryId; if (acceptedPrompt) view.acceptedPrompt = acceptedPrompt;
    this.listeners.forEach((listener: AgentViewListener) => listener(view));
  }
  private async sendCommand(command: LocalAgentCommand): Promise<void> {
    if (!this.sender || !this.engineReady) throw new Error('手机 Agent 尚未就绪，请稍后重试');
    await this.sender(command);
  }
  private session(id: string): LocalSession { const session = this.sessions.get(id); if (!session) throw new Error('全局会话未打开'); return session; }
  private restore(session: LocalSession): void {
    if (!this.engineReady) return;
    this.load(session).then(() => {
      if (session.record.abortPending && !session.runId) this.stopPending(session);
      else this.resumePending();
    }).catch((error: Error) => { session.error = error.message; this.publish(session); });
  }
  private async load(session: LocalSession): Promise<void> {
    if (session.loaded) return;
    if (session.loading) return session.loading;
    const pending = this.accessSession(session).then((value: LocalDurableView) => this.applyView(session, value));
    session.loading = pending; this.publish(session);
    try { await pending; } finally { session.loading = undefined; this.publish(session); }
  }
  private applyView(session: LocalSession, value: LocalDurableView, direction: 'before' | 'after' | 'latest' | 'around' | 'refresh' = 'latest'): void {
    session.accountId = value.accountId; session.modelId = value.modelId; session.thinkingLevel = value.thinkingLevel;
    if (value.messages && value.history) {
      const previous = session.snapshot;
      const incoming: AgentSnapshot = { sessionId: previous.sessionId, cwd: '', projectId: '', title: previous.title, titleRevision: previous.titleRevision,
        status: previous.status, activeRunId: previous.activeRunId, latestSeq: previous.latestSeq, updatedAt: previous.updatedAt,
        lastError: previous.lastError, messages: value.messages, history: value.history };
      session.snapshot = session.loaded ? mergeAgentHistory(session.snapshot, incoming, direction) : incoming;
    }
    session.execution = value.execution;
    let changed = false;
    if (!session.runId) {
      session.snapshot.status = value.execution.status === 'running' ? 'interrupted' : value.execution.status;
      session.snapshot.lastError = value.execution.status === 'failed' ? { code: 'LOCAL_MODEL_ERROR', message: value.execution.reason || '上次任务未完成，请查看执行记录' } : undefined;
      if (session.record.resume && ['done', 'unanswered'].includes(value.execution.requestStatus ?? '')) {
        session.record.resume = undefined; changed = true;
      }
      if (session.record.abortPending && value.execution.status !== 'running') { session.record.abortPending = false; changed = true; }
    }
    if (value.retiredReceipts.length) {
      session.record.receipts = session.record.receipts.filter((receipt: LocalToolReceipt) => !value.retiredReceipts.includes(receipt.id)); changed = true;
    }
    if (changed) this.store.save(session.record);
    session.loaded = true;
  }
  private accessSession(session: LocalSession, selection?: AgentModel, accountId?: string, query: LocalViewQuery = {}): Promise<LocalDurableView> {
    const epoch = this.engineEpoch;
    const pending = session.accessQueue.then(() => {
      if (epoch !== this.engineEpoch) throw new Error('手机引擎已变化，请重试');
      return this.performAccess(session, selection, accountId, query);
    });
    session.accessQueue = pending.then(() => {}, () => {}); return pending;
  }
  private async performAccess(session: LocalSession, selection?: AgentModel, accountId?: string, query: LocalViewQuery = {}): Promise<LocalDurableView> {
    const taskId = session.record.taskId;
    if (this.access.has(taskId) || (session.runId && (selection || query.stopOnly))) throw new Error('会话正在读写，请稍后重试');
    const job = new LocalSessionAccess(); job.runId = 'session-' + util.generateRandomUUID();
    const pending = new Promise<LocalDurableView>((resolve, reject) => { job.resolve = resolve; job.reject = reject; });
    this.access.set(taskId, job);
    job.timer = setTimeout(() => { job.reject(new Error('读取会话超时，请重试')); this.restart?.(); }, 120000);
    this.sendCommand({ kind: 'session', taskId, runId: job.runId, selection, accountId, direction: query.direction, cursor: query.cursor,
      entryId: query.entryId, navigation: query.navigation, offset: query.offset, stopOnly: query.stopOnly,
      detailRef: query.detailRef, field: query.field, limit: query.limit,
      requestId: session.record.resume?.originRunId, receiptIds: session.record.receipts.map((receipt: LocalToolReceipt) => receipt.id)
    }).catch((error: Error) => job.reject(error));
    try { return await pending; } finally { clearTimeout(job.timer); if (this.access.get(taskId) === job) this.access.delete(taskId); }
  }
  private async handleAccess(packet: LocalAgentPacket, session: LocalSession, job: LocalSessionAccess): Promise<void> {
    const taskId = session.record.taskId, runId = job.runId;
    try {
      if (packet.kind === 'session.result') {
        if (packet.error) throw new Error(packet.result || '会话读取失败');
        if (typeof packet.context !== 'string' || packet.context.length > 8 * 1024 * 1024) throw new Error('会话显示记录过大');
        const value = JSON.parse(packet.context) as LocalDurableView;
        if (!value || typeof value.accountId !== 'string' || typeof value.provider !== 'string' || typeof value.modelId !== 'string' ||
          typeof value.thinkingLevel !== 'string' || !this.validExecution(value.execution) || !Array.isArray(value.retiredReceipts) ||
          !value.retiredReceipts.every((id: string) => typeof id === 'string' && /^durable-[1-9]\d*$/.test(id)) ||
          (value.detail !== undefined && !this.validImageDetail(value.detail)) ||
          (!value.navigation && !value.detail && (!Array.isArray(value.messages) || !value.messages.every(validAgentMessage) || !value.history || !validAgentHistory(value.history, false) ||
          new Set(value.messages.map((m: AgentMessage) => m.id)).size !== value.messages.length))) throw new Error('会话显示记录无效');
        job.resolve(value); return;
      }
      let result = '';
      if (packet.kind === 'storage') { packet.requireExisting = session.record.durableReady === true; result = await this.durable.request(taskId, runId, packet); }
      else if (packet.kind === 'durable.ready') { session.record.durableReady = true; this.store.save(session.record); }
      else return;
      await this.sendCommand({ kind: 'reply', taskId, runId, id: packet.id, result });
    } catch (error) {
      if (packet.id) await this.sendCommand({ kind: 'reply', taskId, runId, id: packet.id, error: (error as Error).message });
      else job.reject(error as Error);
    }
  }
  private validExecution(value: LocalExecutionState | undefined): boolean {
    return !!value && ['idle', 'running', 'failed', 'interrupted'].includes(value.status) &&
      (value.requestStatus === undefined || ['missing', 'queued', 'placed', 'done', 'unanswered'].includes(value.requestStatus)) &&
      (value.reason === undefined || typeof value.reason === 'string');
  }
  async loadHistory(taskId: string, direction: 'before' | 'after' | 'latest' | 'around', entryId?: string): Promise<void> {
    const session = this.session(taskId); await this.load(session);
    const cursor = direction === 'before' ? session.snapshot.history?.before : direction === 'after' ? session.snapshot.history?.after : undefined;
    if ((direction === 'before' || direction === 'after') && !cursor) return;
    const value = await this.accessSession(session, undefined, undefined, { direction, cursor, entryId });
    this.applyView(session, value, direction); this.publish(session);
  }
  async readNavigation(taskId: string): Promise<AgentNavigation> {
    const session = this.session(taskId); await this.load(session);
    const anchors: AgentNavigationEntry[] = []; let offset = 0, revision = '';
    while (true) {
      const value = await this.accessSession(session, undefined, undefined, { navigation: true, offset, cursor: revision || undefined });
      const page = value.navigation;
      if (!validAgentNavigation(page, offset) || !page || (revision && revision !== page.revision)) throw new Error('会话导航已变化，请重试');
      revision = page.revision; anchors.push(...page.anchors); offset = page.nextOffset;
      if (!page.hasMore) return { revision, total: page.total, anchors, nextOffset: offset, hasMore: false };
    }
  }
  private validImageDetail(value: AgentDetail): boolean {
    return !!value && /^durable-[1-9]\d*-[0-9]+:[0-9]+$/.test(value.detailRef) && value.field === 'output' &&
      typeof value.text === 'string' && value.text.length <= 32000 && Number.isSafeInteger(value.nextOffset) && value.nextOffset >= 0 &&
      typeof value.hasMore === 'boolean' && /^image\/(png|jpeg|gif|webp)$/.test(value.mimeType || '');
  }
  async readDetail(taskId: string, detailRef: string, field: string, offset: number): Promise<AgentDetail> {
    if (!/^durable-[1-9]\d*-[0-9]+:[0-9]+$/.test(detailRef) || !Number.isSafeInteger(offset) || offset < 0 ||
      !['output', 'thumbnail'].includes(field) || (field === 'thumbnail' && offset !== 0)) throw new Error('图片读取位置无效');
    const session = this.session(taskId); await this.load(session);
    if (field === 'thumbnail') {
      const key = taskId + ':' + detailRef;
      let pending = this.imagePreviews.get(key);
      if (!pending) {
        pending = localImagePreview(detailRef, (position: number) => this.readDetail(taskId, detailRef, 'output', position));
        this.imagePreviews.set(key, pending);
        while (this.imagePreviews.size > 32) this.imagePreviews.delete(this.imagePreviews.keys().next().value!);
        pending.catch(() => { if (this.imagePreviews.get(key) === pending) this.imagePreviews.delete(key); });
      }
      return pending;
    }
    const value = await this.accessSession(session, undefined, undefined, { detailRef, field, offset, limit: 32000 });
    const detail = value.detail;
    if (!detail || detail.detailRef !== detailRef || detail.field !== field || detail.nextOffset !== offset + detail.text.length ||
      (detail.hasMore && detail.nextOffset === offset)) throw new Error('图片内容响应无效');
    return detail;
  }
  private finishTitle(job: LocalNamingJob, title: string | null): void {
    if (this.naming.get(job.taskId) !== job) return;
    this.naming.delete(job.taskId); clearTimeout(job.timer); this.http.cancelRun(job.runId); job.resolve(title);
  }
  cancelTitle(taskId: string): void {
    const job = this.naming.get(taskId); if (!job) return;
    this.finishTitle(job, null);
    this.sendCommand({kind: 'name.stop', taskId, runId: job.runId}).catch(() => {});
  }
  async syncTitle(task: TaskSession): Promise<void> {
    this.cancelTitle(task.id);
    const session = this.sessions.get(task.id); if (!session) return;
    session.snapshot.title = task.title; session.snapshot.titleRevision = task.titleRevision ?? 0;
    this.publish(session);
  }
  async generateTitle(task: TaskSession): Promise<string | null> {
    this.open(task); const session = this.session(task.id); await this.load(session); this.assertIdle(session);
    if (!this.foreground || !this.engineReady) throw new Error('请在前台打开 AgentGo 后生成标题');
    if (this.naming.has(task.id)) throw new Error('标题正在生成');
    const job = new LocalNamingJob(); job.taskId = task.id; job.runId = 'naming-' + util.generateRandomUUID();
    const pending = new Promise<string | null>((resolve) => { job.resolve = resolve; });
    this.naming.set(task.id, job); job.timer = setTimeout(() => this.cancelTitle(task.id), 22000);
    try {
      const account = (await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo) => value.id === session.accountId);
      if (!account || !supportsLocalProvider(account.provider)) throw new Error('请先选择可用的手机模型');
      const credential = await AgentAccountRuntime.credentialForConnection(account.id); credential.apiKey = '';
      if (this.naming.get(task.id) !== job || !this.foreground || session.runId) { this.cancelTitle(task.id); return null; }
      job.account = account;
      const messages = task.messages.filter((m) => ['user', 'assistant'].includes(m.role) && m.text && m.status !== 'failed' && m.status !== 'interrupted');
      const selected = messages.length > 6 ? [messages[0]].concat(messages.slice(-5)) : messages;
      await this.sendCommand({ kind: 'name', taskId: task.id, runId: job.runId, title: task.title,
        context: JSON.stringify(selected.map((m): LocalNamingMessage => ({role: m.role, text: m.text.slice(0,1800)}))),
        credentialReference: localCredentialReference(job.runId, account.provider === 'openai-codex' ? credential.accountId : undefined),
        selection: {provider: account.provider, modelId: session.modelId, baseUrl: account.baseUrl, config: account.config} });
    } catch (_) { this.cancelTitle(task.id); }
    return pending;
  }
  private async handleNaming(packet: LocalAgentPacket, job: LocalNamingJob): Promise<void> {
    if (packet.kind === 'name.result') {
      const title = typeof packet.title === 'string' && packet.title.trim().length > 0 && packet.title.length <= 80 ? packet.title.trim() : null;
      this.finishTitle(job, title); return;
    }
    if (packet.kind === 'http.cancel') { if (packet.id?.startsWith(job.runId + '-http-')) this.http.cancel(packet.id); return; }
    if (packet.kind !== 'http') return;
    try {
      if (!this.foreground || !job.account) throw new Error('命名已取消');
      const account = (await AgentAccountRuntime.store().list()).find((a: AgentAccountInfo) => a.id === job.account?.id);
      if (!account || account.updatedAt !== job.account.updatedAt) throw new Error('模型配置已更新');
      const credential = await AgentAccountRuntime.credentialForConnection(account.id);
      try {
        if (this.naming.get(job.taskId) !== job) return;
        await this.http.request(packet, account, credential, (value: LocalAgentCommand) => { this.sendCommand(value).catch(() => {}); });
      } finally { credential.apiKey = ''; }
    } catch (_) { if (this.naming.get(job.taskId) === job) await this.sendCommand({kind: 'http.error', taskId: job.taskId, runId: job.runId, id: packet.id, error: '标题请求未完成'}); }
  }
  async selectModel(taskId: string, accountId: string, modelId: string, thinkingLevel?: string): Promise<void> {
    const session = this.session(taskId); await this.load(session); this.assertIdle(session, true);
    const account = (await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo) => value.id === accountId);
    this.assertIdle(session, true);
    if (!account || !supportsLocalProvider(account.provider)) throw new Error('该模型服务暂不支持手机执行');
    if (!agentAccountModels(account).some((model) => model.id === modelId)) throw new Error('该供应商不支持此模型');
    session.busy = true; this.publish(session);
    try {
      await session.toolQueue.catch(() => {});
      this.applyView(session, await this.accessSession(session, { provider: account.provider, modelId,
        thinkingLevel: agentModelThinkingLevel(account.provider, modelId, thinkingLevel ?? session.thinkingLevel) }, accountId), 'refresh');
      session.error = '';
    } catch (error) { session.loaded = false; throw error as Error; }
    finally { session.busy = false; this.publish(session); if (!session.error) this.resumePending(); }
  }
  private assertIdle(session: LocalSession, allowPaused: boolean = false): void {
    if (session.busy || session.loading || this.access.has(session.record.taskId) || session.runId) throw new Error('会话执行中，请结束后再操作');
    if (!allowPaused && session.record.resume?.paused) throw new Error('会话已暂停，请先恢复或停止后再操作');
    if (!allowPaused && session.execution.status === 'running' && !session.record.resume) throw new Error('上次任务尚未结束，请先停止');
  }
  async send(task: TaskSession, preserveDraft: boolean = false, replaceEntryId?: string): Promise<void> {
    if (task.draft.trim()) this.requireMembership();
    this.cancelTitle(task.id);
    this.open(task); const session = this.session(task.id); await this.load(session); this.assertIdle(session);
    if (task.archived || task.deletion || !this.foreground) throw new Error('请在前台打开未归档的全局会话');
    const prompt = task.draft.trim(); if (!prompt) return;
    if (prompt.length > 128000) throw new Error('消息过长，请分段发送');
    if (!this.engineReady) throw new Error('手机 Agent 尚未就绪');
    session.busy = true; session.error = ''; this.publish(session);
    try {
      if (!session.accountId && session.modelId) throw new Error('请先为此会话选择模型服务');
      const accounts = (await AgentAccountRuntime.store().list()).filter((account: AgentAccountInfo) => supportsLocalProvider(account.provider));
      const account = session.accountId ? accounts.find((value: AgentAccountInfo) => value.id === session.accountId) : accounts[0];
      if (!account) throw new Error('请先配置并选择可在手机使用的模型服务');
      const credential = await AgentAccountRuntime.credentialForConnection(account.id);
      credential.apiKey = '';
      const machineInstructions = await MachineInstructionsRuntime.read(resolveInstructionsTarget([], 'local'));
      if (!this.foreground || !this.engineReady) throw new Error('已暂停发送，请返回 App 后重试');
      const modelId = agentSessionModelId(account, session.modelId);
      if (!agentAccountModels(account).some((model) => model.id === modelId)) throw new Error('请重新选择模型');
      const thinkingLevel = agentModelThinkingLevel(account.provider, modelId, session.thinkingLevel);
      if (!session.record.durableReady || session.accountId !== account.id || session.modelId !== modelId || session.thinkingLevel !== thinkingLevel)
        this.applyView(session, await this.accessSession(session, { provider: account.provider, modelId, thinkingLevel }, account.id));
      if (!this.foreground || !this.engineReady) throw new Error('已暂停发送，请返回 App 后重试');
      session.account = account; session.stopping = false;
      const runId = 'local-' + util.generateRandomUUID(); session.runId = runId;
      // Commit the new prompt with the run marker before the Web engine can start.
      session.record.resume={originRunId:runId,prompt,paused:false,replaceEntryId,preserveDraft};
      this.event(session, runId, 'run.started', { prompt, replaceEntryId });
      this.store.save(session.record); this.publish(session, preserveDraft || replaceEntryId ? '' : prompt);
      await this.sendCommand({ kind: 'start', taskId: task.id, runId, requestId: runId, replaceEntryId, abortPrevious: session.record.abortPending, prompt,
        mcpServers: await McpService.manager().list(), machineInstructions: machineInstructions.content, credentialReference: localCredentialReference(runId, account.provider === 'openai-codex' ? credential.accountId : undefined),
        selection: { provider: account.provider, modelId, thinkingLevel: session.thinkingLevel,
          baseUrl: account.baseUrl, config: account.config } });
    } catch (error) {
      session.error = (error as Error).message;
      if (session.runId) this.interrupt(session, session.error);
      throw error as Error;
    } finally { session.busy = false; this.publish(session); }
  }
  async continueTask(task: TaskSession): Promise<void> {
    this.open(task); const session = this.session(task.id); await this.load(session); this.assertIdle(session, true);
    if (session.record.resume?.paused) { await this.resume(session); return; }
    if (!['failed', 'interrupted'].includes(session.snapshot.status)) throw new Error('当前没有可继续的中断任务');
    await this.send(task, true);
  }
  stop(taskId: string): void {
    const session = this.sessions.get(taskId); const runId = session?.runId;
    LinuxSandboxRuntime.cancelSession(taskId).catch((error: Error): void => { if (session) { session.error = error.message; this.publish(session); } });
    if(!session)return;
    session.record.resume=undefined;session.record.abortPending=true;session.pausing=false;try{this.store.save(session.record);}catch(_){session.error='停止状态保存失败，请检查存储空间';}
    if(!runId){this.publish(session);if(this.engineReady)this.stopPending(session);return;}
    session.stopping = true; this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId); this.publish(session);
    this.sendCommand({ kind: 'stop', taskId, runId }).catch(() => this.interrupt(session, '手机执行已停止'));
    setTimeout(() => {
      if (session.runId !== runId) return;
      this.interrupt(session, '手机执行已停止；未确认的操作请先查询结果'); this.restart?.();
    }, 3000);
  }
  private stopPending(session: LocalSession): void {
    if (session.busy || session.stopping || session.runId || !session.record.abortPending || !this.engineReady) return;
    session.stopping = true; session.busy = true; this.publish(session);
    const cancel = async (): Promise<void> => {
      await session.toolQueue.catch(() => {});
      const value = await this.accessSession(session, undefined, undefined, { stopOnly: true });
      this.applyView(session, value, 'refresh'); session.error = '';
    };
    cancel().catch((error: Error) => { session.error = error.message; }).finally(() => {
      session.stopping = false; session.busy = false; this.publish(session);
    });
  }
  assertCanForget(taskId: string): void { LinuxSandboxRuntime.assertIdle(taskId); const session = this.sessions.get(taskId); if (session) this.assertIdle(session); }
  async forget(taskId: string): Promise<void> {
    this.assertCanForget(taskId); this.cancelTitle(taskId);
    LinuxSandboxRuntime.forget(taskId);
    await this.durable.remove(taskId); this.store.remove(taskId); this.sessions.delete(taskId);
  }
  private event(session: LocalSession, runId: string, type: string, data: AgentEventData): void {
    const event: AgentEvent = { sessionId: session.record.taskId, runId: session.record.resume?.originRunId ?? session.snapshot.activeRunId ?? runId, seq: session.snapshot.latestSeq + 1, type, time: new Date().toISOString(), data };
    session.snapshot = applyAgentEvent(session.snapshot, event);
    if (type === 'run.started' || type === 'run.resumed') CuratedPluginRuntime.beginSession(session.record.taskId);
    if (!session.snapshot.activeRunId) { session.runId = ''; CuratedPluginRuntime.releaseSession(session.record.taskId); }
  }
  private interrupt(session: LocalSession, message: string): void {
    const runId = session.runId; if (!runId) return;
    this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId); this.event(session, runId, 'run.interrupted', { message, code: 'LOCAL_INTERRUPTED' });
    session.error = '';
    session.stopping = false; session.busy = false;
    try { this.store.save(session.record); } catch (_) { session.error = '执行已停止，但历史保存失败，请检查存储空间'; }
    this.publish(session);
  }
  receive(raw: string): void { this.handle(raw).catch(() => {}); }
  private async handle(raw: string): Promise<void> {
    if (raw.length > 10 * 1024 * 1024) return;
    const packet = JSON.parse(raw) as LocalAgentPacket;
    if (packet.kind === 'ready') {
      const epoch = this.engineEpoch; await this.storageClosing;
      if (epoch !== this.engineEpoch) return;
      this.engineReady = true; this.sessions.forEach((s: LocalSession) => { this.publish(s); this.restore(s); }); return;
    }
    const naming = this.naming.get(packet.taskId ?? '');
    if (naming && packet.runId === naming.runId) { await this.handleNaming(packet, naming); return; }
    const session = this.sessions.get(packet.taskId ?? ''); const runId = packet.runId ?? '';
    const access = this.access.get(packet.taskId ?? '');
    if (session && access && access.runId === runId) { await this.handleAccess(packet, session, access); return; }
    if (!session || !runId || session.runId !== runId) return;
    const taskId = session.record.taskId;
    const reply = (result: string = '', error: string = ''): Promise<void> => this.sendCommand({ kind: 'reply', taskId, runId, id: packet.id, result, error });
    try {
      if(packet.kind==='event'&&packet.type==='run.paused'){this.settlePause(session,runId);return;}
      if (packet.kind === 'event') {
        if (!packet.type || !packet.data || !['message.delta', 'message.completed', 'tool.started', 'tool.completed', 'run.completed', 'run.failed', 'run.stopped'].includes(packet.type)) return;
        this.event(session, runId, packet.type, packet.data);
        if (packet.type === 'run.completed') session.execution = { status: 'idle', requestStatus: 'done' };
        else if (packet.type === 'run.failed') session.execution = { status: 'failed', requestStatus: 'unanswered', reason: packet.data.message };
        else if (packet.type === 'run.stopped') session.execution = { status: 'interrupted', requestStatus: 'unanswered', reason: 'aborted' };
        if (packet.type !== 'message.delta') { this.publish(session); }
        else if (session.publishTimer === -1) session.publishTimer = setTimeout(() => this.publish(session), 50);
        if (!session.runId) {
          this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId); session.stopping = false; session.record.resume=undefined;
          if (packet.type === 'run.failed') session.record.abortPending = true;
          this.store.save(session.record);
          // Abort or a lost acknowledgement can leave receipts after the live bridge closes.
          if (session.record.receipts.length > 0) this.accessSession(session).then((value: LocalDurableView) => {
            if (value.retiredReceipts.length === 0) return;
            session.record.receipts = session.record.receipts.filter((receipt: LocalToolReceipt) => !value.retiredReceipts.includes(receipt.id));
            this.store.save(session.record);
          }).catch(() => {});
        }
      } else if (packet.kind === 'abort.completed') {
        session.record.abortPending = false; this.store.save(session.record); await reply();
      } else if (packet.kind === 'durable.ready') {
        session.record.durableReady = true; this.store.save(session.record); await reply();
      } else if (packet.kind === 'storage') {
        packet.requireExisting = session.record.durableReady === true;
        await reply(await this.durable.request(taskId, runId, packet));
      } else if (packet.kind === 'session.replaced') {
        if (!session.record.resume?.replaceEntryId || !packet.context || packet.context.length > 8 * 1024 * 1024) throw new Error('编辑消息确认无效');
        const value = JSON.parse(packet.context) as LocalDurableView;
        if (!value.messages || !value.messages.every(validAgentMessage) || !value.history || !validAgentHistory(value.history, false)) throw new Error('编辑后的历史无效');
        session.snapshot.messages = value.messages; session.snapshot.history = value.history;
        this.publish(session, '', session.record.resume.replaceEntryId); await reply();
      } else if (packet.kind === 'projection') {
        if (typeof packet.context !== 'string' || packet.context.length > 8 * 1024 * 1024) throw new Error('会话显示记录过大');
        const patch = JSON.parse(packet.context) as LocalHistoryPatch;
        if (!patch || !Array.isArray(patch.messages) || !patch.messages.every(validAgentMessage) || !patch.history || !validAgentHistory(patch.history, false) ||
          !this.validExecution(patch.execution) || new Set(patch.messages.map((message: AgentMessage) => message.id)).size !== patch.messages.length) throw new Error('会话显示记录无效');
        applyLocalHistoryPatch(session.snapshot, patch); session.execution = patch.execution; this.publish(session); await reply();
      } else if (packet.kind === 'tool.committed') {
        if (!packet.toolCallId || !/^durable-[1-9]\d*$/.test(packet.toolCallId)) throw new Error('操作回执标识无效');
        session.record.receipts = session.record.receipts.filter((receipt: LocalToolReceipt) => receipt.id !== packet.toolCallId);
        this.store.save(session.record); await reply();
      } else if (packet.kind === 'tool.lookup') {
        await reply(JSON.stringify(session.record.receipts.find((receipt: LocalToolReceipt) => receipt.id === packet.toolCallId) ?? null));
      } else if (packet.kind === 'tool.begin' || packet.kind === 'tool.end') {
        if (!packet.name || !/^mcp__[a-z0-9_]+__[A-Za-z0-9_]+$/.test(packet.name) || !packet.toolCallId || packet.toolCallId.length > 200) throw new Error('MCP 回执无效');
        let receipt = session.record.receipts.find((value: LocalToolReceipt) => value.id === packet.toolCallId);
        if (packet.kind === 'tool.begin') {
          if (session.stopping || session.pausing || !this.executable()) throw new Error('执行已停止');
          if (receipt) throw new Error('MCP 工具已有执行回执，请查询结果，不可重复执行');
          receipt = { id: packet.toolCallId, state: 'started' }; session.record.receipts.push(receipt);
        } else {
          if (!receipt || receipt.state !== 'started' || typeof packet.result !== 'string' || packet.result.length > 900000) throw new Error('MCP 结果无效');
          receipt.state = 'completed'; receipt.result = packet.result; receipt.error = packet.error === true;
        }
        this.store.save(session.record); await reply();
      } else if (packet.kind === 'tool') {
        const operation = async (): Promise<void> => {
          if (session.stopping || session.runId !== runId || !this.executable() || session.pausing) { await reply('', '执行已停止'); return; }
          if (!packet.toolCallId || !packet.name || !packet.args || !this.tools) { await reply('', 'App 工具请求无效'); return; }
          const previous = session.record.receipts.find((r: LocalToolReceipt) => r.id === packet.toolCallId);
          if (previous && (previous.state === 'completed' || findCapabilityDefinition(packet.name)?.readOnly !== true)) {
            await reply(previous.result ?? '', previous.state === 'started' ? '此操作结果未确认，请先查询，不可重复执行' : previous.error ? previous.result ?? '工具执行失败' : ''); return;
          }
          const receipt: LocalToolReceipt = previous ?? { id: packet.toolCallId, state: 'started' };
          if (!previous) session.record.receipts.push(receipt);
          this.store.save(session.record);
          try {
            const result = await this.tools(packet.name, packet.args, taskId, taskId + ":" + packet.toolCallId);
            if (result.length > 1024 * 1024) throw new Error('工具结果过大，请缩小查询范围后重试');
            receipt.result = result; receipt.state = 'completed'; this.store.save(session.record);
            await reply(receipt.result);
          } catch (error) { await reply('', (error as Error).message); }
        };
        const running = session.scheduler.submit(findCapabilityDefinition(packet.name ?? '')?.readOnly === true, operation);
        session.toolQueue = Promise.all([session.toolQueue.catch(() => {}), running]).then(() => {});
        await running;
      } else if (packet.kind === 'mcp.http') {
        await this.mcpHttp.request(packet, (command: LocalAgentCommand) => { this.sendCommand(command).catch(() => {}); },
          (): boolean => !session.stopping && !session.pausing && this.executable() && session.runId === runId);
      } else if (packet.kind === 'mcp.http.cancel' && packet.id?.startsWith(runId + '-http-mcp-')) {
        this.mcpHttp.cancel(packet.id);
      } else if (packet.kind === 'http') {
        if (session.stopping || session.pausing || !this.executable() || !session.account) throw new Error('执行已停止');
        const account = (await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo) => value.id === session.accountId);
        if (!account || account.updatedAt !== session.account.updatedAt) throw new Error('模型配置已更改，请重新发送');
        const credential = await AgentAccountRuntime.credentialForConnection(account.id);
        if (session.stopping || session.runId !== runId) return;
        try {
          await this.http.request(packet, account, credential, (value: LocalAgentCommand) => { this.sendCommand(value).catch(() => {}); });
        } finally { credential.apiKey = ''; }
      } else if (packet.kind === 'http.cancel' && packet.id?.startsWith(runId + '-http-')) this.http.cancel(packet.id);
    } catch (error) {
      const message = (error as Error).message || '手机 Agent 操作失败';
      if (packet.kind === 'http' || packet.kind === 'mcp.http') await this.sendCommand({ kind: 'http.error', taskId, runId, id: packet.id, error: message });
      else if (packet.id) await reply('', message);
      else this.interrupt(session, message);
    }
  }
}
