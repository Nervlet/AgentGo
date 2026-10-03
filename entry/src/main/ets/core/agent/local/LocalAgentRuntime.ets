import { McpService } from '../../mcp/McpService';
import { McpHttp } from '../../mcp/McpHttp';
import { MachineInstructionsRuntime } from '../../instructions/MachineInstructionsRuntime';
import { resolveInstructionsTarget } from '../../instructions/MachineInstructionsModels';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { TaskSession, isGlobalTask } from '../../workspace/WorkbenchModels';
import { AgentView, AgentViewListener } from '../AgentRuntime';
import { AgentAccountInfo, agentProviderModels, agentAccountModels, agentSessionModelId, agentModelThinkingLevel } from '../AgentAccount';
import { AgentAccountRuntime } from '../AgentAccountRuntime';
import { AgentEvent, AgentEventData } from '../AgentProtocol';
import { applyAgentEvent, validAgentMessage } from '../AgentState';
import { AgentMessage } from '../AgentProtocol';
import { LocalDurableStorage } from './LocalDurableStorage';
import { LocalAgentPacket, LocalAgentCommand, LocalAgentRecord, LocalToolExecutor, LocalToolReceipt } from './LocalAgentProtocol';
import { LocalAgentStore } from './LocalAgentStore';
import { LocalAgentHttp } from './LocalAgentHttp';
import { supportsLocalProvider } from './LocalModelPolicy';
import { localCredentialReference } from './LocalCredentialReference';
import { LocalToolScheduler } from './LocalToolScheduler';
import { findCapabilityDefinition } from '../../application/CapabilityDefinitions';
interface LocalPromptBlock { type: string; text: string; }
interface LocalPromptMessage { role: string; content: LocalPromptBlock[]; timestamp: number; }
interface LocalNamingMessage { role: string; text: string; }
class LocalNamingJob {
  taskId: string = ''; runId: string = ''; account?: AgentAccountInfo; timer: number = -1;
  resolve: (title: string | null) => void = () => {};
}
class LocalSession {
  record: LocalAgentRecord; busy: boolean = false; error: string = ''; stopping: boolean = false;
  toolQueue: Promise<void> = Promise.resolve();
  scheduler: LocalToolScheduler = new LocalToolScheduler();
  pausing: boolean = false;
  account?: AgentAccountInfo; publishTimer: number = -1;
  constructor(record: LocalAgentRecord) { this.record = record; }
}
export class LocalAgentRuntime {
  private requireMembership: () => void = (): void => {};
  setMembershipPolicy(policy: () => void): void { this.requireMembership = policy; }
  private static current?: LocalAgentRuntime;
  private store: LocalAgentStore;
  private durable: LocalDurableStorage;
  private storageClosing: Promise<void> = Promise.resolve();
  private engineEpoch: number = 0;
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
    this.sessions.forEach((session: LocalSession)=>{if(session.record.resume?.paused&&!session.busy&&!session.pausing)this.resume(session).catch(()=>{});});
  }
  private pause(session: LocalSession): void {
    const runId=session.record.snapshot.activeRunId;if(!runId||session.stopping||session.pausing)return;
    session.pausing=true;if(session.record.resume)session.record.resume.paused=true;
    try{this.store.save(session.record);}catch(_){session.error='后台进度保存失败';}
    this.sendCommand({kind:'pause',taskId:session.record.taskId,runId}).catch(()=>this.settlePause(session,runId));
    this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId);
    setTimeout(()=>{if(session.record.snapshot.activeRunId===runId)this.restart?.();},2500);
  }
  private settlePause(session: LocalSession, runId: string): void {
    if(session.record.snapshot.activeRunId!==runId)return;
    if(session.record.resume)session.record.resume.paused=true;
    this.event(session,runId,'run.paused',{});session.pausing=false;session.busy=false;session.stopping=false;
    try{this.store.save(session.record);}catch(_){session.error='后台进度保存失败';}
    this.publish(session);if(this.foreground)this.resumePending();
  }
  private async resume(session: LocalSession): Promise<void> {
    if(!session.record.resume?.paused||session.busy||!this.foreground||!this.engineReady)return;
    session.busy=true;this.publish(session);
    try {
      await session.toolQueue.catch(()=>{});
      if(!session.record.resume?.paused||!this.foreground||!this.engineReady||!this.executable())return;
      const account=(await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo)=>value.id===session.record.accountId);
      if(!account)throw new Error('恢复任务前请重新选择模型服务');
      const credential=await AgentAccountRuntime.credentialForConnection(account.id);credential.apiKey='';
      const instructions=await MachineInstructionsRuntime.read(resolveInstructionsTarget([],'local'));
      if(!session.record.resume?.paused||!this.foreground||!this.engineReady||!this.executable())return;
      const runId='local-'+util.generateRandomUUID();session.account=account;session.error='';session.stopping=false;
      session.record.resume.paused=false;this.event(session,runId,'run.resumed',{});this.store.save(session.record);this.publish(session);
      await this.sendCommand({kind:'start',taskId:session.record.taskId,runId,resume:true,prompt:session.record.resume.prompt,requestId:session.record.resume.originRunId,
        context:session.record.context,receipts:session.record.receipts,machineInstructions:instructions.content,mcpServers:await McpService.manager().list(),
        credentialReference:localCredentialReference(runId,account.provider === 'openai-codex' ? credential.accountId : undefined),selection:{provider:account.provider,modelId:session.record.modelId,
        thinkingLevel:session.record.thinkingLevel,baseUrl:account.baseUrl,config:account.config}});
    } catch(error) {
      session.error=(error as Error).message;
      const runId=session.record.snapshot.activeRunId;if(runId){this.event(session,runId,'run.paused',{});if(session.record.resume)session.record.resume.paused=true;this.store.save(session.record);}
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
    this.engineReady = false; this.sender = undefined;
    this.engineEpoch += 1; this.storageClosing = this.durable.closeAll();
    this.storageClosing.catch(() => {});
    this.sessions.forEach((session: LocalSession) => { const runId=session.record.snapshot.activeRunId; if(runId){this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId);this.settlePause(session,runId);} this.publish(session); });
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
      const record: LocalAgentRecord = saved ?? { version: 3, taskId: task.id, accountId: '', modelId: '', thinkingLevel: '', context: '[]', receipts: [],
        snapshot: { sessionId: task.id, cwd: '', projectId: '', title: task.title, status: 'idle', activeRunId: null,
          latestSeq: 0, updatedAt: new Date().toISOString(), messages: [] } };
      const session = new LocalSession(record); this.sessions.set(task.id, session);
      if(record.snapshot.activeRunId){
        if(record.resume){record.resume.paused=true;this.event(session,record.snapshot.activeRunId,'run.paused',{});this.store.save(record);}
        else this.interrupt(session, '上次手机执行已中断。历史已保留，请先核对未确认操作的结果。');
      }
      if(record.resume?.paused)Promise.resolve().then(()=>this.resumePending());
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
    return { taskId, connected: this.engineReady, busy: session?.busy ?? false,
      status: session?.stopping ? '正在停止' : session?.pausing ? '正在保存后台进度' : record?.resume?.paused ? (session?.error ? '恢复受阻，请查看原因' : this.foreground ? '正在恢复任务' : '已暂停，返回 App 后继续') : record?.snapshot.activeRunId ? (this.foreground ? '正在手机执行' : '正在后台执行') : this.engineReady ? '手机 Agent 已就绪' : '正在准备手机 Agent',
      error: session?.error || record?.snapshot.lastError?.message || '', accountId: record?.accountId ?? '', modelId: record?.modelId ?? '', thinkingLevel: record?.thinkingLevel ?? '',
      snapshot: record?.snapshot, tools: [], capabilities: ['app.tools'], queue: [],
      paused: session?.pausing === true || record?.resume?.paused === true,
      sshState: { phase: 'idle', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 } };
  }
  subscribe(listener: AgentViewListener): void { this.listeners.add(listener); }
  unsubscribe(listener: AgentViewListener): void { this.listeners.delete(listener); }
  private publish(session: LocalSession, acceptedPrompt: string = ''): void {
    if (session.publishTimer !== -1) { clearTimeout(session.publishTimer); session.publishTimer = -1; }
    this.activity(session.record.taskId,session.busy||!!session.record.snapshot.activeRunId);
    const view = this.view(session.record.taskId); if (acceptedPrompt) view.acceptedPrompt = acceptedPrompt;
    this.listeners.forEach((listener: AgentViewListener) => listener(view));
  }
  private async sendCommand(command: LocalAgentCommand): Promise<void> {
    if (!this.sender || !this.engineReady) throw new Error('手机 Agent 尚未就绪，请稍后重试');
    await this.sender(command);
  }
  private session(id: string): LocalSession { const session = this.sessions.get(id); if (!session) throw new Error('全局会话未打开'); return session; }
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
    const previous = session.record.snapshot.title; const revision = session.record.snapshot.titleRevision;
    session.record.snapshot.title = task.title; session.record.snapshot.titleRevision = task.titleRevision ?? 0;
    try { this.store.save(session.record); } catch (error) { session.record.snapshot.title = previous; session.record.snapshot.titleRevision = revision; throw error as Error; }
    this.publish(session);
  }
  async generateTitle(task: TaskSession): Promise<string | null> {
    this.open(task); const session = this.session(task.id); this.assertIdle(session);
    if (!this.foreground || !this.engineReady) throw new Error('请在前台打开 AgentGo 后生成标题');
    if (this.naming.has(task.id)) throw new Error('标题正在生成');
    const job = new LocalNamingJob(); job.taskId = task.id; job.runId = 'naming-' + util.generateRandomUUID();
    const pending = new Promise<string | null>((resolve) => { job.resolve = resolve; });
    this.naming.set(task.id, job); job.timer = setTimeout(() => this.cancelTitle(task.id), 22000);
    try {
      const account = (await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo) => value.id === session.record.accountId);
      if (!account || !supportsLocalProvider(account.provider)) throw new Error('请先选择可用的手机模型');
      const credential = await AgentAccountRuntime.credentialForConnection(account.id); credential.apiKey = '';
      if (this.naming.get(task.id) !== job || !this.foreground || session.record.snapshot.activeRunId) { this.cancelTitle(task.id); return null; }
      job.account = account;
      const messages = task.messages.filter((m) => ['user', 'assistant'].includes(m.role) && m.text && m.status !== 'failed' && m.status !== 'interrupted');
      const selected = messages.length > 6 ? [messages[0]].concat(messages.slice(-5)) : messages;
      await this.sendCommand({ kind: 'name', taskId: task.id, runId: job.runId, title: task.title,
        context: JSON.stringify(selected.map((m): LocalNamingMessage => ({role: m.role, text: m.text.slice(0,1800)}))),
        credentialReference: localCredentialReference(job.runId, account.provider === 'openai-codex' ? credential.accountId : undefined),
        selection: {provider: account.provider, modelId: session.record.modelId, baseUrl: account.baseUrl, config: account.config} });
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
    const session = this.session(taskId); this.assertIdle(session);
    const account = (await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo) => value.id === accountId);
    this.assertIdle(session);
    if (!account || !supportsLocalProvider(account.provider)) throw new Error('该模型服务暂不支持手机执行');
    if (!agentAccountModels(account).some((model) => model.id === modelId)) throw new Error('该供应商不支持此模型');
    const previousAccount = session.record.accountId; const previousModel = session.record.modelId; const previousThinking = session.record.thinkingLevel;
    session.record.accountId = accountId; session.record.modelId = modelId;
    session.record.thinkingLevel = agentModelThinkingLevel(account.provider, modelId, thinkingLevel ?? previousThinking);
    try { this.store.save(session.record); } catch (error) {
      session.record.accountId = previousAccount; session.record.modelId = previousModel; session.record.thinkingLevel = previousThinking;
      throw error as Error;
    }
    this.publish(session);
  }
  private assertIdle(session: LocalSession): void {
    if (session.busy || session.record.snapshot.activeRunId) throw new Error('会话执行中，请结束后再操作');
    if (session.record.resume?.paused) throw new Error('会话已暂停，请先恢复或停止后再操作');
  }
  async send(task: TaskSession): Promise<void> {
    if (task.draft.trim()) this.requireMembership();
    this.cancelTitle(task.id);
    this.open(task); const session = this.session(task.id); this.assertIdle(session);
    if (task.archived || !this.foreground) throw new Error('请在前台打开未归档的全局会话');
    const prompt = task.draft.trim(); if (!prompt) return;
    if (prompt.length > 128000) throw new Error('消息过长，请分段发送');
    if (!this.engineReady) throw new Error('手机 Agent 尚未就绪');
    session.busy = true; session.error = ''; this.publish(session);
    try {
      const accounts = (await AgentAccountRuntime.store().list()).filter((account: AgentAccountInfo) => supportsLocalProvider(account.provider));
      const account = session.record.accountId ? accounts.find((value: AgentAccountInfo) => value.id === session.record.accountId) : accounts[0];
      if (!account) throw new Error('请先配置并选择可在手机使用的模型服务');
      const credential = await AgentAccountRuntime.credentialForConnection(account.id);
      credential.apiKey = '';
      const machineInstructions = await MachineInstructionsRuntime.read(resolveInstructionsTarget([], 'local'));
      if (!this.foreground || !this.engineReady) throw new Error('已暂停发送，请返回 App 后重试');
      const modelId = agentSessionModelId(account, session.record.modelId);
      if (!agentAccountModels(account).some((model) => model.id === modelId)) throw new Error('请重新选择模型');
      session.record.accountId = account.id; session.record.modelId = modelId;
      session.record.thinkingLevel = agentModelThinkingLevel(account.provider, modelId, session.record.thinkingLevel);
      session.account = account; session.stopping = false; session.record.receipts = [];
      const runId = 'local-' + util.generateRandomUUID();
      // Commit the new prompt with the run marker before the Web engine can start.
      const previousContext = session.record.context;
      const message: LocalPromptMessage = { role: 'user', content: [{ type: 'text', text: prompt }], timestamp: Date.now() };
      // Stored context is a validated JSON array; preserve provider-specific message fields.
      const context = previousContext.trim();
      session.record.context = context.slice(0, -1) + (JSON.parse(context).length ? ',' : '') + JSON.stringify(message) + ']';
      session.record.resume={originRunId:runId,prompt,paused:false};
      this.event(session, runId, 'run.started', { prompt });
      this.store.save(session.record); this.publish(session, prompt);
      await this.sendCommand({ kind: 'start', taskId: task.id, runId, requestId: runId, abortPrevious: session.record.abortPending, prompt, context: previousContext,
        mcpServers: await McpService.manager().list(), machineInstructions: machineInstructions.content, credentialReference: localCredentialReference(runId, account.provider === 'openai-codex' ? credential.accountId : undefined),
        selection: { provider: account.provider, modelId, thinkingLevel: session.record.thinkingLevel,
          baseUrl: account.baseUrl, config: account.config } });
    } catch (error) {
      session.error = (error as Error).message;
      if (session.record.snapshot.activeRunId) this.interrupt(session, session.error);
      throw error as Error;
    } finally { session.busy = false; this.publish(session); }
  }
  stop(taskId: string): void {
    const session = this.sessions.get(taskId); const runId = session?.record.snapshot.activeRunId;
    if(!session)return;
    session.record.resume=undefined;session.record.abortPending=true;session.pausing=false;try{this.store.save(session.record);}catch(_){session.error='停止状态保存失败，请检查存储空间';}
    if(!runId){session.error='';this.publish(session);return;}
    session.stopping = true; this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId); this.publish(session);
    this.sendCommand({ kind: 'stop', taskId, runId }).catch(() => this.interrupt(session, '手机执行已停止'));
    setTimeout(() => {
      if (session.record.snapshot.activeRunId !== runId) return;
      this.interrupt(session, '手机执行已停止；未确认的操作请先查询结果'); this.restart?.();
    }, 3000);
  }
  assertCanForget(taskId: string): void { const session = this.sessions.get(taskId); if (session) this.assertIdle(session); }
  async forget(taskId: string): Promise<void> {
    this.assertCanForget(taskId); this.cancelTitle(taskId);
    await this.durable.remove(taskId); this.store.remove(taskId); this.sessions.delete(taskId);
  }
  private event(session: LocalSession, runId: string, type: string, data: AgentEventData): void {
    const event: AgentEvent = { sessionId: session.record.taskId, runId, seq: session.record.snapshot.latestSeq + 1, type, time: new Date().toISOString(), data };
    session.record.snapshot = applyAgentEvent(session.record.snapshot, event);
  }
  private interrupt(session: LocalSession, message: string): void {
    const runId = session.record.snapshot.activeRunId; if (!runId) return;
    this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId); this.event(session, runId, 'run.interrupted', { message, code: 'LOCAL_INTERRUPTED' });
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
      this.engineReady = true; this.sessions.forEach((s: LocalSession) => this.publish(s)); this.resumePending(); return;
    }
    const naming = this.naming.get(packet.taskId ?? '');
    if (naming && packet.runId === naming.runId) { await this.handleNaming(packet, naming); return; }
    const session = this.sessions.get(packet.taskId ?? ''); const runId = packet.runId ?? '';
    if (!session || !runId || session.record.snapshot.activeRunId !== runId) return;
    const taskId = session.record.taskId;
    const reply = (result: string = '', error: string = ''): Promise<void> => this.sendCommand({ kind: 'reply', taskId, runId, id: packet.id, result, error });
    try {
      if(packet.kind==='event'&&packet.type==='run.paused'){this.settlePause(session,runId);return;}
      if (packet.kind === 'event') {
        if (!packet.type || !packet.data || !['message.delta', 'message.completed', 'tool.started', 'tool.completed', 'run.completed', 'run.failed', 'run.stopped'].includes(packet.type)) return;
        this.event(session, runId, packet.type, packet.data);
        if (packet.type !== 'message.delta') { this.store.save(session.record); this.publish(session); }
        else if (session.publishTimer === -1) session.publishTimer = setTimeout(() => this.publish(session), 50);
        if (!session.record.snapshot.activeRunId) {
          this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId); session.stopping = false; session.record.resume=undefined;
          if (packet.type === 'run.failed') session.record.abortPending = true;
          this.store.save(session.record);
        }
      } else if (packet.kind === 'abort.completed') {
        session.record.abortPending = false; this.store.save(session.record); await reply();
      } else if (packet.kind === 'durable.ready') {
        session.record.durableReady = true; this.store.save(session.record); await reply();
      } else if (packet.kind === 'storage') {
        packet.requireExisting = session.record.durableReady === true;
        await reply(await this.durable.request(taskId, runId, packet));
      } else if (packet.kind === 'projection') {
        if (typeof packet.context !== 'string' || packet.context.length > 8 * 1024 * 1024) throw new Error('会话显示记录过大');
        const messages = JSON.parse(packet.context) as AgentMessage[];
        if (!Array.isArray(messages) || !messages.every(validAgentMessage) || new Set(messages.map((message: AgentMessage) => message.id)).size !== messages.length) throw new Error('会话显示记录无效');
        session.record.snapshot.messages = messages; this.store.save(session.record); this.publish(session); await reply();
      } else if (packet.kind === 'tool.lookup') {
        await reply(JSON.stringify(session.record.receipts.find((receipt: LocalToolReceipt) => receipt.id === packet.toolCallId) ?? null));
      } else if (packet.kind === 'checkpoint') {
        if (typeof packet.context !== 'string' || packet.context.length > 4 * 1024 * 1024 || !Array.isArray(JSON.parse(packet.context))) throw new Error('全局会话上下文过大或无效');
        session.record.context = packet.context; this.store.save(session.record); await reply();
      } else if (packet.kind === 'tool.begin' || packet.kind === 'tool.end') {
        if (!packet.name || !/^mcp__[a-z0-9_]+__[A-Za-z0-9_]+$/.test(packet.name) || !packet.toolCallId || packet.toolCallId.length > 200) throw new Error('MCP 回执无效');
        let receipt = session.record.receipts.find((value: LocalToolReceipt) => value.id === packet.toolCallId);
        if (packet.kind === 'tool.begin') {
          if (session.stopping || session.pausing || !this.executable()) throw new Error('执行已停止');
          if (receipt) throw new Error('MCP 工具已有执行回执，请查询结果，不可重复执行');
          receipt = { id: packet.toolCallId, kind: 'mcp', state: 'started' }; session.record.receipts.push(receipt);
        } else {
          if (!receipt || receipt.state !== 'started' || typeof packet.result !== 'string' || packet.result.length > 128000) throw new Error('MCP 结果无效');
          receipt.state = 'completed'; receipt.result = packet.result; receipt.error = packet.error === true;
        }
        this.store.save(session.record); await reply();
      } else if (packet.kind === 'tool') {
        const operation = async (): Promise<void> => {
          if (session.stopping || session.record.snapshot.activeRunId !== runId || !this.executable() || session.pausing) { await reply('', '执行已停止'); return; }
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
          (): boolean => !session.stopping && !session.pausing && this.executable() && session.record.snapshot.activeRunId === runId);
      } else if (packet.kind === 'mcp.http.cancel' && packet.id?.startsWith(runId + '-http-mcp-')) {
        this.mcpHttp.cancel(packet.id);
      } else if (packet.kind === 'http') {
        if (session.stopping || session.pausing || !this.executable() || !session.account) throw new Error('执行已停止');
        const account = (await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo) => value.id === session.record.accountId);
        if (!account || account.updatedAt !== session.account.updatedAt) throw new Error('模型配置已更改，请重新发送');
        const credential = await AgentAccountRuntime.credentialForConnection(account.id);
        if (session.stopping || session.record.snapshot.activeRunId !== runId) return;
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
