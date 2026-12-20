import { AppIdentityRuntime } from '../../identity/AppIdentityRuntime';
import { modelChoiceAvailable, requireAvailableModel, allowedModelProviders } from '../AgentProviderPolicy';
import { AgentModelPreferences } from '../AgentModelPreferences';
import { accountForModel } from '../AgentModelChoice';
import { agentSupportsFastMode } from '../AgentAccount';
import { localized } from '../../../shared/i18n/Localization';
import { McpService } from '../../mcp/McpService';
import { CuratedPluginRuntime } from '../../plugins/CuratedPluginRuntime';
import { McpHttp } from '../../mcp/McpHttp';
import { MachineInstructionsRuntime } from '../../instructions/MachineInstructionsRuntime';
import { resolveInstructionsTarget } from '../../instructions/MachineInstructionsModels';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { TaskSession, isGlobalTask } from '../../workspace/WorkbenchModels';
import { attachmentPrompt, LOCAL_ATTACHMENT_TARGET } from '../../workspace/TaskAttachment';
import { AgentView, AgentViewListener } from '../AgentRuntime';
import { AgentAccountInfo, agentProviderModels, agentAccountModels, agentSessionModelId, agentModelThinkingLevel } from '../AgentAccount';
import { AgentAccountRuntime } from '../AgentAccountRuntime';
import { AgentEvent, AgentEventData, AgentSnapshot, AgentModel, AgentNavigation, AgentNavigationEntry, AgentDetail } from '../AgentProtocol';
import { applyAgentEvent, validAgentMessage, validAgentHistory, validAgentNavigation, mergeAgentHistory } from '../AgentState';
import { AgentMessage, SideChatTurn, SideChatPassage } from '../AgentProtocol';
import { LocalDurableStorage } from './LocalDurableStorage';
import { LocalAgentPacket, LocalAgentCommand, LocalAgentRecord, LocalDurableView, LocalViewQuery, LocalExecutionState, LocalHistoryPatch, LocalToolExecutor, LocalToolReceipt } from './LocalAgentProtocol';
import { LOCAL_WORKSPACE_SHELL_TOOL, LocalShellExecutor } from './LocalAgentProtocol';
import { applyLocalHistoryPatch } from './LocalAgentProjection';
import { LocalAgentStore } from './LocalAgentStore';
import { LocalAgentHttp } from './LocalAgentHttp';
import { supportsLocalProvider } from './LocalModelPolicy';
import { localCredentialReference } from './LocalCredentialReference';
import { LocalToolScheduler } from './LocalToolScheduler';
import { localImagePreview } from './LocalImagePreview';
import { findCapabilityDefinition } from '../../application/CapabilityDefinitions';
import { LocalBrowserContinuation, LocalBrowserRequest, LocalBrowserRuntime, RetainedBrowserTab, appArkWebAvailable, validLocalBrowserRequest } from '../../browser/LocalBrowserRuntime';

const DEVICE_BROWSER_TOOL: string = 'device_browser';
interface LocalBrowserImage { type: string; mimeType: string; data: string; }
interface LocalBrowserImageResult { content: LocalBrowserImage[]; }
interface LocalNamingMessage { role: string; text: string; }
class LocalNamingJob {
  taskId: string = ''; runId: string = ''; key: string = ''; suggestion: boolean = false; sideChat: boolean = false;
  account?: AgentAccountInfo; timer: number = -1;
  resolve: (title: string | null) => void = () => {};
}
class LocalSessionAccess {
  runId: string = ''; timer: number = -1;
  resolve: (value: LocalDurableView) => void = () => {};
  reject: (error: Error) => void = () => {};
}
interface LocalCancelableCall { cancelled: boolean; }
interface LocalBrowserResume { originRunId: string; tab: RetainedBrowserTab; inspected: boolean; }
class LocalSession {
  cancelableCalls: Map<string, LocalCancelableCall> = new Map<string, LocalCancelableCall>();
  browserRunId: string = '';
  browserContinuation?: LocalBrowserContinuation;
  browserResume?: LocalBrowserResume;
  record: LocalAgentRecord; busy: boolean = false; error: string = ''; errorResource?: Resource; stopping: boolean = false;
  toolQueue: Promise<void> = Promise.resolve();
  scheduler: LocalToolScheduler = new LocalToolScheduler();
  pausing: boolean = false;
  account?: AgentAccountInfo; publishTimer: number = -1;
  snapshot: AgentSnapshot; runId: string = ''; sideMessages: SideChatPassage[] = [];
  execution: LocalExecutionState = { status: 'idle' };
  accessQueue: Promise<void> = Promise.resolve();
  accountId: string = ''; modelId: string = ''; thinkingLevel: string = ''; fastMode: boolean = false; provider: string = '';
  loaded: boolean = false; loading?: Promise<void>;
  constructor(record: LocalAgentRecord, task: TaskSession) {
    this.record = record; this.loaded = !record.durableReady;
    this.snapshot = { sessionId: task.id, cwd: '', projectId: '', title: task.title, titleRevision: task.titleRevision,
      status: record.resume ? 'interrupted' : 'idle', activeRunId: null, latestSeq: 0, updatedAt: new Date().toISOString(), messages: [] };
  }
}
export class LocalAgentRuntime {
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
  private localShell?: LocalShellExecutor;
  private executable: () => boolean = (): boolean => this.foreground;
  private activity: (id: string, active: boolean) => void = () => {};
  setExecutionPolicy(executable: () => boolean, activity: (id: string, active: boolean) => void): void {this.executable=executable;this.activity=activity;}
  executionChanged(active: boolean): void {
    if(!active)this.sessions.forEach((session: LocalSession)=>this.pause(session));
    else if(this.foreground)this.resumePending();
  }
  private resumePending(): void {
    if(!this.foreground||!this.engineReady||!this.executable()||!AppIdentityRuntime.signedIn())return;
    this.sessions.forEach((session: LocalSession)=>{if(session.loaded&&!session.loading&&session.record.resume?.paused&&!session.busy&&!session.pausing)this.resume(session).catch(()=>{});});
  }
  private suspendBrowser(session: LocalSession): void {
    const pending = session.record.resume;
    if (session.browserRunId && session.browserRunId === session.runId && pending && !pending.recovery) {
      const previous = session.browserResume;
      const tab = previous?.tab ?? LocalBrowserRuntime.rememberTab('', session.record.taskId);
      session.browserResume = tab && (!previous || previous.originRunId === pending.originRunId) && LocalBrowserRuntime.sameTab(tab) ?
        { originRunId: pending.originRunId, tab, inspected: false } : undefined;
    }
    session.browserRunId = ''; session.browserContinuation = undefined;
  }

  private pause(session: LocalSession): void {
    const runId=session.runId;if(!runId||session.stopping||session.pausing)return;
    this.suspendBrowser(session);
    session.pausing=true;if(session.record.resume)session.record.resume.paused=true;
    try{this.store.save(session.record);}catch(_){this.setErrorResource(session, $r('app.string.agent_could_not_save_background_progress_354'));}
    this.sendCommand({kind:'pause',taskId:session.record.taskId,runId}).catch(()=>this.settlePause(session,runId));
    this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId);
    setTimeout(()=>{if(session.runId===runId)this.restart?.();},2500);
  }
  private settlePause(session: LocalSession, runId: string): void {
    if(session.runId!==runId)return;
    this.suspendBrowser(session);
    if(session.record.resume)session.record.resume.paused=true;
    this.event(session,runId,'run.paused',{});session.pausing=false;session.busy=false;session.stopping=false;
    try{this.store.save(session.record);}catch(_){this.setErrorResource(session, $r('app.string.agent_could_not_save_background_progress_354'));}
    session.loaded = false; this.publish(session); if (this.engineReady) this.restore(session);
  }
  private async resume(session: LocalSession): Promise<void> {
    if(!session.record.resume?.paused||session.busy||!this.foreground||!this.engineReady)return;
    session.busy=true;this.publish(session);
    try {
      const identity = AppIdentityRuntime.access();
      await session.toolQueue.catch(()=>{});
      if(!session.record.resume?.paused||!this.foreground||!this.engineReady||!this.executable())return;
      const account=(await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo)=>value.id===session.accountId);
      if(!account)throw new Error(localized($r('app.string.agent_select_a_model_service_again_before_restoring_the_task_355')));
      requireAvailableModel({ provider: account.provider, modelId: session.modelId, baseUrl: account.baseUrl });
      const credential=await AgentAccountRuntime.credentialForConnection(account.id);credential.apiKey='';
      const instructions=await MachineInstructionsRuntime.read(resolveInstructionsTarget([],'local'));
      if(!session.record.resume?.paused||!this.foreground||!this.engineReady||!this.executable())return;
      const mcpServers = await McpService.manager().list(); identity();
      const pending = session.record.resume;
      if (!pending?.paused || !this.foreground || !this.engineReady || !this.executable()) return;
      const browser = session.browserResume;
      const restoreBrowser = !pending.recovery && appArkWebAvailable() && browser?.originRunId === pending.originRunId &&
        LocalBrowserRuntime.sameTab(browser.tab);
      const runId='local-'+util.generateRandomUUID();session.runId=runId;session.account=account;this.setError(session, '');session.stopping=false;
      session.browserRunId = restoreBrowser ? runId : '';
      if (restoreBrowser && browser) browser.inspected = false;
      else session.browserResume = undefined;
      session.browserContinuation = undefined;
      pending.paused=false;this.event(session,runId,'run.resumed',{});this.store.save(session.record);this.publish(session);
      await this.sendCommand({ kind: 'start', taskId: session.record.taskId, runId, resume: true, prompt: pending.prompt,
        requestId: pending.originRunId, replaceEntryId: pending.replaceEntryId, recovery: pending.recovery, recoveryRevision: pending.recoveryRevision,
        restoredBrowser: restoreBrowser || undefined, machineInstructions: instructions.content, mcpServers,
        credentialReference:localCredentialReference(runId,account.provider === 'openai-codex' ? credential.accountId : undefined),selection:{provider:account.provider,modelId:session.modelId,
        thinkingLevel:session.thinkingLevel,baseUrl:account.baseUrl,config:account.config}});
    } catch(error) {
      this.setError(session, (error as Error).message);
      const runId=session.runId;if(runId){this.event(session,runId,'run.paused',{});if(session.record.resume)session.record.resume.paused=true;this.store.save(session.record);}
    } finally {session.busy=false;this.publish(session);}
  }
  private mcpHttp: McpHttp = new McpHttp();
  private http: LocalAgentHttp = new LocalAgentHttp();
  private constructor(context: common.UIAbilityContext) { this.store = new LocalAgentStore(context); this.durable = new LocalDurableStorage(context); }
  static configure(context: common.UIAbilityContext): void { if (!LocalAgentRuntime.current) LocalAgentRuntime.current = new LocalAgentRuntime(context); }
  static manager(): LocalAgentRuntime { if (!LocalAgentRuntime.current) throw new Error(localized($r('app.string.agent_on_device_agent_is_not_initialized_356'))); return LocalAgentRuntime.current; }
  setTools(executor: LocalToolExecutor): void { this.tools = executor; }
  setLocalShell(executor: LocalShellExecutor): void { this.localShell = executor; }
  attach(sender: (command: LocalAgentCommand) => Promise<void>, restart: () => void): void {
    if (this.sender) this.detach();
    this.sender = sender; this.restart = restart; this.engineReady = false;
  }
  retryEngine(): void { if (!this.engineReady) this.restart?.(); }
  detach(): void {
    this.naming.forEach((job: LocalNamingJob) => this.cancelAuxiliaryText(job.key));
    this.access.forEach((job: LocalSessionAccess) => { clearTimeout(job.timer); job.reject(new Error(localized($r('app.string.agent_on_device_engine_disconnected_try_again_357')))); });
    this.access.clear();
    this.imagePreviews.clear();
    this.engineReady = false; this.sender = undefined;
    this.engineEpoch += 1; this.storageClosing = this.durable.closeAll();
    this.storageClosing.catch(() => {});
    this.sessions.forEach((session: LocalSession) => { const runId=session.runId; if(runId){this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId);this.settlePause(session,runId);} this.publish(session); });
  }
  setForeground(active: boolean): void {
    this.foreground = active;
    if (!active) {
      this.sessions.forEach((session: LocalSession) => {
        if (LocalBrowserRuntime.backgroundAllowed() && session.browserContinuation?.current('', session.record.taskId) === true) return;
        this.suspendBrowser(session);
      });
      this.naming.forEach((job: LocalNamingJob) => this.cancelAuxiliaryText(job.key));
    }
    if(active){if(!this.engineReady)this.retryEngine();this.resumePending();}
    else if(!this.executable())this.executionChanged(false);
  }
  open(task: TaskSession): AgentView {
    if (!isGlobalTask(task)) throw new Error(localized($r('app.string.agent_this_is_not_a_global_session_358')));
    if (!this.sessions.has(task.id)) {
      const saved = this.store.load(task.id);
      if (!saved && task.messages.length > 0) throw new Error(localized($r('app.string.agent_global_session_context_is_missing_existing_chat_history_is_359')));
      const record: LocalAgentRecord = saved ?? { taskId: task.id, receipts: [] };
      const session = new LocalSession(record, task); this.sessions.set(task.id, session);
      if (record.resume) { record.resume.paused = true; this.store.save(record); }
      this.restore(session);
    }
    return this.view(task.id);
  }
  async openForTitle(task: TaskSession): Promise<AgentView> {
    this.open(task);
    if (!this.engineReady) throw new Error(localized($r('app.string.agent_on_device_agent_is_not_ready_try_again_later_370')));
    await this.load(this.session(task.id));
    return this.view(task.id);
  }
  restoreTasks(tasks: TaskSession[]): void {
    this.sessions.forEach((session: LocalSession)=>{const task=tasks.find((item: TaskSession)=>item.id===session.record.taskId);
      if(task?.archived&&session.record.resume?.paused)this.stop(task.id);
    });
    tasks.filter((task: TaskSession)=>isGlobalTask(task)&&!task.archived).forEach((task: TaskSession)=>{try{this.open(task);}catch(_){} });
  }
  private setError(session: LocalSession, message: string): void {
    session.errorResource = undefined;
    session.error = message;
  }
  private setErrorResource(session: LocalSession, resource: Resource): void {
    session.errorResource = resource;
    session.error = localized(resource);
  }
  view(taskId: string): AgentView {
    const session = this.sessions.get(taskId); const record = session?.record;
    const error = session?.errorResource ? localized(session.errorResource) : session?.error ?? '';
    const allowed = !session?.provider || modelChoiceAvailable({ provider: session.provider, modelId: session.modelId });
    return { taskId, connected: this.engineReady, busy: (session?.busy ?? false) || !!session?.loading,
      status: session?.loading ? localized($r('app.string.agent_loading_session_360')) : session?.stopping ? localized($r('app.string.agent_stopping_361')) : session?.pausing ? localized($r('app.string.agent_saving_background_progress_362')) : record?.resume?.paused ? (session?.error ? localized($r('app.string.agent_recovery_blocked_check_the_reason_363')) : this.foreground ? localized($r('app.string.agent_restoring_task_364')) : localized($r('app.string.agent_paused_return_to_the_app_to_continue_365'))) : session?.runId ? (this.foreground ? localized($r('app.string.agent_running_on_device_366')) : localized($r('app.string.agent_running_in_background_367'))) : this.engineReady ? localized($r('app.string.agent_on_device_agent_ready_368')) : localized($r('app.string.agent_preparing_on_device_agent_369')),
      error: error || session?.snapshot.lastError?.message || '', connectionError: error,
      accountId: allowed ? session?.accountId ?? '' : '', modelId: allowed ? session?.modelId ?? '' : '', thinkingLevel: session?.thinkingLevel ?? '', fastMode: session?.fastMode ?? false,
      snapshot: session && (session.loaded || session.snapshot.messages.length > 0) ? session.snapshot : undefined, tools: [], capabilities: ['app.tools', 'session.edit', 'runs.recover'], queue: [],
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
    if (!this.sender || !this.engineReady) throw new Error(localized($r('app.string.agent_on_device_agent_is_not_ready_try_again_later_370')));
    requireAvailableModel(command.selection);
    if (command.selection) command.allowedModelProviders = allowedModelProviders();
    if (command.kind === 'start' && this.localShell?.available()) command.localShellAvailable = true;
    await this.sender(command);
  }
  private session(id: string): LocalSession { const session = this.sessions.get(id); if (!session) throw new Error(localized($r('app.string.agent_global_session_is_not_open_371'))); return session; }
  private restore(session: LocalSession): void {
    if (!this.engineReady) return;
    this.load(session).then(() => {
      if (session.record.abortPending && !session.runId) this.stopPending(session);
      else this.resumePending();
    }).catch((error: Error) => { this.setError(session, error.message); this.publish(session); });
  }
  private async load(session: LocalSession): Promise<void> {
    if (session.loaded) return;
    if (session.loading) return session.loading;
    const pending = this.accessSession(session).then((value: LocalDurableView) => this.applyView(session, value));
    session.loading = pending; this.publish(session);
    try { await pending; } finally { session.loading = undefined; this.publish(session); }
  }
  private applyView(session: LocalSession, value: LocalDurableView, direction: 'before' | 'after' | 'latest' | 'around' | 'refresh' = 'latest'): void {
    session.provider = value.provider;
    session.accountId = value.accountId; session.modelId = value.modelId; session.thinkingLevel = value.thinkingLevel; session.fastMode = value.fastMode === true;
    if (value.messages && value.history) {
      const previous = session.snapshot;
      const incoming: AgentSnapshot = { sessionId: previous.sessionId, cwd: '', projectId: '', title: previous.title, titleRevision: previous.titleRevision,
        status: previous.status, activeRunId: previous.activeRunId, latestSeq: previous.latestSeq, updatedAt: previous.updatedAt,
        lastError: previous.lastError, messages: value.messages, history: value.history };
      session.snapshot = session.loaded ? mergeAgentHistory(session.snapshot, incoming, direction) : incoming;
    }
    if (value.sideMessages) session.sideMessages = value.sideMessages;
    session.execution = value.execution;
    let changed = false;
    if (!session.runId) {
      session.snapshot.status = value.execution.status === 'running' ? 'interrupted' : value.execution.status;
      session.snapshot.lastError = value.execution.status === 'failed' ? { code: 'LOCAL_MODEL_ERROR', message: value.execution.reason || localized($r('app.string.agent_the_previous_task_did_not_finish_check_execution_history_372')) } : undefined;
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
      if (epoch !== this.engineEpoch) throw new Error(localized($r('app.string.agent_on_device_engine_changed_try_again_373')));
      return this.performAccess(session, selection, accountId, query);
    });
    session.accessQueue = pending.then(() => {}, () => {}); return pending;
  }
  private async performAccess(session: LocalSession, selection?: AgentModel, accountId?: string, query: LocalViewQuery = {}): Promise<LocalDurableView> {
    const taskId = session.record.taskId;
    if (this.access.has(taskId) || (session.runId && (selection || query.stopOnly))) throw new Error(localized($r('app.string.agent_session_storage_is_busy_try_again_later_374')));
    const job = new LocalSessionAccess(); job.runId = 'session-' + util.generateRandomUUID();
    const pending = new Promise<LocalDurableView>((resolve, reject) => { job.resolve = resolve; job.reject = reject; });
    this.access.set(taskId, job);
    job.timer = setTimeout(() => { job.reject(new Error(localized($r('app.string.agent_loading_session_timed_out_try_again_375')))); this.restart?.(); }, 120000);
    this.sendCommand({ kind: 'session', taskId, runId: job.runId, selection, accountId, direction: query.direction, cursor: query.cursor,
      entryId: query.entryId, navigation: query.navigation, offset: query.offset, stopOnly: query.stopOnly,
      detailRef: query.detailRef, field: query.field, limit: query.limit,
      requestId: session.record.resume?.originRunId, receiptIds: session.record.receipts.map((receipt: LocalToolReceipt) => receipt.id)
    }).catch((error: Error) => job.reject(error));
    try { return await pending; } finally { clearTimeout(job.timer); if (this.access.get(taskId) === job) this.access.delete(taskId); }
  }
  private async handleAccess(packet: LocalAgentPacket, session: LocalSession, job: LocalSessionAccess): Promise<void> {
    const taskId = session.record.taskId;
    const runId = job.runId;
    try {
      if (packet.kind === 'session.result') {
        if (packet.error) throw new Error(packet.result || localized($r('app.string.agent_could_not_load_session_376')));
        if (typeof packet.context !== 'string' || packet.context.length > 8 * 1024 * 1024) throw new Error(localized($r('app.string.agent_session_display_records_are_too_large_377')));
        const value = JSON.parse(packet.context) as LocalDurableView;
        if (!value || typeof value.accountId !== 'string' || typeof value.provider !== 'string' || typeof value.modelId !== 'string' ||
          typeof value.thinkingLevel !== 'string' || (value.fastMode !== undefined && typeof value.fastMode !== 'boolean') || !this.validExecution(value.execution) || !Array.isArray(value.retiredReceipts) ||
          !value.retiredReceipts.every((id: string) => typeof id === 'string' && /^durable-[1-9]\d*$/.test(id)) ||
          (value.detail !== undefined && !this.validImageDetail(value.detail)) ||
          (!value.navigation && !value.detail && (!Array.isArray(value.messages) || !value.messages.every(validAgentMessage) || !value.history || !validAgentHistory(value.history, false) ||
          new Set(value.messages.map((m: AgentMessage) => m.id)).size !== value.messages.length))) throw new Error(localized($r('app.string.agent_invalid_session_display_records_378')));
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
    const anchors: AgentNavigationEntry[] = []; let offset = 0;
    let revision = '';
    while (true) {
      const value = await this.accessSession(session, undefined, undefined, { navigation: true, offset, cursor: revision || undefined });
      const page = value.navigation;
      if (!validAgentNavigation(page, offset) || !page || (revision && revision !== page.revision)) throw new Error(localized($r('app.string.agent_session_navigation_changed_try_again_379')));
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
      !['output', 'thumbnail'].includes(field) || (field === 'thumbnail' && offset !== 0)) throw new Error(localized($r('app.string.agent_invalid_image_location_380')));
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
      (detail.hasMore && detail.nextOffset === offset)) throw new Error(localized($r('app.string.agent_invalid_image_content_response_381')));
    return detail;
  }
  private finishTitle(job: LocalNamingJob, title: string | null): void {
    if (this.naming.get(job.key) !== job) return;
    this.naming.delete(job.key); clearTimeout(job.timer); this.http.cancelRun(job.runId); job.resolve(title);
  }
  cancelTitle(taskId: string): void { this.cancelAuxiliaryText(taskId); }
  cancelPromptSuggestion(taskId: string): void { this.cancelAuxiliaryText('suggestion:' + taskId); }
  private cancelAuxiliaryText(key: string): void {
    const job = this.naming.get(key); if (!job) return;
    this.finishTitle(job, null);
    this.sendCommand({kind: 'name.stop', taskId: job.taskId, runId: job.runId}).catch(() => {});
  }
  async syncTitle(task: TaskSession): Promise<void> {
    this.cancelTitle(task.id);
    const session = this.sessions.get(task.id); if (!session) return;
    session.snapshot.title = task.title; session.snapshot.titleRevision = task.titleRevision ?? 0;
    this.publish(session);
  }
  generateTitle(task: TaskSession): Promise<string | null> { return this.generateAuxiliaryText(task); }
  generatePromptSuggestion(task: TaskSession, runId: string, current: () => boolean): Promise<string | null> {
    return this.generateAuxiliaryText(task, runId, current);
  }
  private async generateAuxiliaryText(task: TaskSession, runId?: string, current: () => boolean = (): boolean => true): Promise<string | null> {
    const identity = AppIdentityRuntime.access();
    this.open(task); const session = this.session(task.id); await this.load(session); this.assertIdle(session);
    if (!current() || (runId && session.snapshot.status !== 'idle')) return null;
    if (!this.foreground || !this.engineReady) throw new Error(localized($r('app.string.agent_open_agentgo_in_the_foreground_before_generating_a_title_382')));
    const key = runId ? 'suggestion:' + task.id : task.id;
    if (this.naming.has(key)) throw new Error(localized($r('app.string.agent_generating_title_383')));
    const job = new LocalNamingJob(); job.taskId = task.id; job.runId = 'naming-' + util.generateRandomUUID();
    job.key = key; job.suggestion = !!runId;
    const pending = new Promise<string | null>((resolve) => { job.resolve = resolve; });
    this.naming.set(key, job); job.timer = setTimeout(() => this.cancelAuxiliaryText(key), runId ? 10000 : 22000);
    try {
      const account = (await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo) => value.id === session.accountId);
      if (!account || !supportsLocalProvider(account.provider)) throw new Error(localized($r('app.string.agent_select_an_available_on_device_model_first_384')));
      const credential = await AgentAccountRuntime.credentialForConnection(account.id); credential.apiKey = '';
      if (this.naming.get(key) !== job) return null;
      if (!current() || !this.foreground || session.runId) { this.cancelAuxiliaryText(key); return null; }
      job.account = account;
      const messages: LocalNamingMessage[] = [];
      const appendVisible = (role: string, text: string, status?: string): void => {
        if (['user', 'assistant'].includes(role) && text && status !== 'failed' && status !== 'interrupted') messages.push({ role, text });
      };
      if (runId) session.snapshot.messages.forEach((m) => appendVisible(m.role, m.text, m.status));
      else task.messages.forEach((m) => appendVisible(m.role, m.text, m.status));
      const selected = runId ? messages.slice(-4) : messages.length > 6 ? [messages[0]].concat(messages.slice(-5)) : messages;
      identity();
      await this.sendCommand({ kind: 'name', taskId: task.id, runId: job.runId, title: task.title, suggestPrompt: !!runId,
        context: JSON.stringify(selected.map((m): LocalNamingMessage => ({role: m.role, text: m.text.slice(0,1800)}))),
        credentialReference: localCredentialReference(job.runId, account.provider === 'openai-codex' ? credential.accountId : undefined),
        selection: {provider: account.provider, modelId: session.modelId, baseUrl: account.baseUrl, config: account.config} });
    } catch (_) { if (this.naming.get(key) === job) this.cancelAuxiliaryText(key); }
    return pending;
  }
  cancelSideChat(taskId: string, requestId: string): void {
    const key = 'side:' + taskId;
    if (this.naming.get(key)?.runId === requestId) this.cancelAuxiliaryText(key);
  }
  async askSideChat(task: TaskSession, requestId: string, prompt: string, sideTurns: SideChatTurn[], current: () => boolean): Promise<string | null> {
    const identity = AppIdentityRuntime.access();
    const session = this.sessions.get(task.id);
    const key = 'side:' + task.id;
    if (!session || !this.foreground || !this.engineReady || this.naming.has(key) || !current()) return null;
    const job = new LocalNamingJob();
    job.key = key; job.taskId = task.id; job.runId = requestId; job.sideChat = true;
    const pending = new Promise<string | null>((resolve) => { job.resolve = resolve; });
    const context = JSON.stringify(session.sideMessages);
    this.naming.set(key, job); job.timer = setTimeout(() => this.cancelAuxiliaryText(key), 40000);
    try {
      const modelId = session.modelId;
      const accountId = session.accountId;
      const account = (await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo) => value.id === accountId);
      if (!account || !supportsLocalProvider(account.provider)) { this.cancelSideChat(task.id, requestId); return null; }
      const credential = await AgentAccountRuntime.credentialForConnection(account.id);
      credential.apiKey = '';
      if (!current() || !this.foreground || this.naming.get(key) !== job) { this.cancelSideChat(task.id, requestId); return null; }
      job.account = account;
      identity();
      await this.sendCommand({ kind: 'name', taskId: task.id, runId: requestId, prompt, sideTurns,
        context,
        credentialReference: localCredentialReference(requestId, account.provider === 'openai-codex' ? credential.accountId : undefined),
        selection: { provider: account.provider, modelId, baseUrl: account.baseUrl, config: account.config } });
    } catch (_) { this.cancelSideChat(task.id, requestId); }
    return pending;
  }
  private async handleNaming(packet: LocalAgentPacket, job: LocalNamingJob): Promise<void> {
    if (packet.kind === 'side.result') {
      if (job.sideChat) this.finishTitle(job, typeof packet.sideAnswer === 'string' ? packet.sideAnswer.slice(0, 12000) : null);
      return;
    }
    if (packet.kind === 'name.result') {
      const value = job.suggestion ? packet.suggestion : packet.title;
      const clean = typeof value === 'string' && value.trim().length > 0 && value.length <= (job.suggestion ? 160 : 80) ? value.trim() : null;
      this.finishTitle(job, clean); return;
    }
    if (packet.kind === 'http.cancel') { if (packet.id?.startsWith(job.runId + '-http-')) this.http.cancel(packet.id); return; }
    if (packet.kind !== 'http') return;
    try {
      if (!this.foreground || !job.account) throw new Error(localized($r('app.string.agent_naming_canceled_385')));
      const account = (await AgentAccountRuntime.store().list()).find((a: AgentAccountInfo) => a.id === job.account?.id);
      if (!account || account.updatedAt !== job.account.updatedAt) throw new Error(localized($r('app.string.agent_model_configuration_updated_386')));
      const credential = await AgentAccountRuntime.credentialForConnection(account.id);
      try {
        if (this.naming.get(job.key) !== job) return;
        await this.http.request(packet, account, credential, (value: LocalAgentCommand) => { this.sendCommand(value).catch(() => {}); });
      } finally { credential.apiKey = ''; }
    } catch (_) { if (this.naming.get(job.key) === job) await this.sendCommand({kind: 'http.error', taskId: job.taskId, runId: job.runId, id: packet.id, error: localized($r('app.string.agent_title_request_incomplete_387'))}); }
  }
  async selectModel(taskId: string, accountId: string, modelId: string, thinkingLevel?: string, fastMode?: boolean): Promise<void> {
    const session = this.session(taskId); await this.load(session); this.assertIdle(session, true);
    const account = (await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo) => value.id === accountId);
    this.assertIdle(session, true);
    if (!account || !supportsLocalProvider(account.provider)) throw new Error(localized($r('app.string.agent_this_model_service_does_not_support_on_device_execution_388')));
    if (!agentAccountModels(account).some((model) => model.id === modelId)) throw new Error(localized($r('app.string.agent_this_provider_does_not_support_the_selected_model_389')));
    session.busy = true; this.publish(session);
    try {
      await session.toolQueue.catch(() => {});
      this.applyView(session, await this.accessSession(session, { provider: account.provider, modelId,
        thinkingLevel: agentModelThinkingLevel(account.provider, modelId, thinkingLevel ?? session.thinkingLevel),
        fastMode: agentSupportsFastMode(account.provider, modelId) && (fastMode ?? session.fastMode) }, accountId), 'refresh');
      this.setError(session, '');
    } catch (error) { session.loaded = false; throw error as Error; }
    finally { session.busy = false; this.publish(session); if (!session.error) this.resumePending(); }
  }
  private assertIdle(session: LocalSession, allowPaused: boolean = false): void {
    if (session.busy || session.loading || this.access.has(session.record.taskId) || session.runId) throw new Error(localized($r('app.string.agent_the_session_is_running_wait_for_it_to_finish_390')));
    if (!allowPaused && session.record.resume?.paused) throw new Error(localized($r('app.string.agent_the_session_is_paused_resume_or_stop_it_first_391')));
    if (!allowPaused && session.execution.status === 'running' && !session.record.resume) throw new Error(localized($r('app.string.agent_the_previous_task_has_not_ended_stop_it_first_392')));
  }
  async send(task: TaskSession, preserveDraft: boolean = false, replaceEntryId?: string, recovery?: 'continue' | 'retry',
    browserContinuation?: LocalBrowserContinuation): Promise<void> {
    const identity = AppIdentityRuntime.access();
    this.cancelTitle(task.id); this.cancelPromptSuggestion(task.id);
    this.open(task); const session = this.session(task.id); await this.load(session); this.assertIdle(session);
    if (task.archived || task.deletion || !this.foreground) throw new Error(localized($r('app.string.agent_open_an_unarchived_global_session_in_the_foreground_393')));
    const prompt = recovery ? '' : attachmentPrompt(task.draft, task.attachments ?? [], LOCAL_ATTACHMENT_TARGET); if (!recovery && !prompt) return;
    const recoveryRevision = recovery ? session.snapshot.history?.revision : undefined;
    if (recovery && (!recoveryRevision || !['failed', 'interrupted'].includes(session.snapshot.status))) throw new Error(localized($r('app.string.agent_no_interrupted_task_is_available_to_continue_189')));
    if (prompt.length > 128000) throw new Error(localized($r('app.string.agent_message_is_too_long_split_it_into_smaller_messages_394')));
    if (!this.engineReady) throw new Error(localized($r('app.string.agent_on_device_agent_is_not_ready_395')));
    session.busy = true; this.setError(session, ''); this.publish(session);
    try {
      if (!session.accountId && session.modelId) throw new Error(localized($r('app.string.agent_select_a_model_service_for_this_session_first_396')));
      const accounts = (await AgentAccountRuntime.store().list()).filter((account: AgentAccountInfo) => supportsLocalProvider(account.provider));
      const initial = !session.accountId ? AgentModelPreferences.resolve(accounts) : undefined;
      const account = session.accountId ? accounts.find((value: AgentAccountInfo) => value.id === session.accountId) :
        initial ? accountForModel(accounts, initial) : undefined;
      if (!account) throw new Error(localized($r('app.string.agent_configure_and_select_a_model_service_supported_on_this_397')));
      const credential = await AgentAccountRuntime.credentialForConnection(account.id);
      credential.apiKey = '';
      const machineInstructions = await MachineInstructionsRuntime.read(resolveInstructionsTarget([], 'local'));
      if (!this.foreground || !this.engineReady) throw new Error(localized($r('app.string.agent_sending_paused_return_to_the_app_and_try_again_398')));
      const modelId = initial?.modelId ?? agentSessionModelId(account, session.modelId);
      if (!agentAccountModels(account).some((model) => model.id === modelId)) throw new Error(localized($r('app.string.agent_select_a_model_again_399')));
      const thinkingLevel = agentModelThinkingLevel(account.provider, modelId, initial?.thinkingLevel ?? session.thinkingLevel);
      if (initial) session.fastMode = initial.fastMode === true;
      if (!session.record.durableReady || session.accountId !== account.id || session.modelId !== modelId || session.thinkingLevel !== thinkingLevel)
        this.applyView(session, await this.accessSession(session, { provider: account.provider, modelId, thinkingLevel, fastMode: session.fastMode && agentSupportsFastMode(account.provider, modelId) }, account.id));
      if (!this.foreground || !this.engineReady) throw new Error(localized($r('app.string.agent_sending_paused_return_to_the_app_and_try_again_398')));
      const mcpServers = await McpService.manager().list(); identity();
      session.account = account; session.stopping = false;
      const runId = 'local-' + util.generateRandomUUID(); session.runId = runId;
      const browser = !recovery && !preserveDraft && this.foreground && appArkWebAvailable() &&
        LocalBrowserRuntime.available('', task.id, browserContinuation);
      session.browserRunId = browser ? runId : '';
      session.browserContinuation = browser ? browserContinuation : undefined;
      session.browserResume = undefined;
      // Commit the new prompt with the run marker before the Web engine can start.
      session.record.resume={originRunId:runId,prompt,paused:false,replaceEntryId,preserveDraft,recovery,recoveryRevision};
      this.event(session, runId, 'run.started', { prompt, replaceEntryId, operation: recovery });
      this.store.save(session.record); this.publish(session, preserveDraft || replaceEntryId ? '' : prompt);
      await this.sendCommand({ kind: 'start', taskId: task.id, runId, requestId: runId, replaceEntryId, recovery, recoveryRevision, abortPrevious: session.record.abortPending, prompt,
        localBrowserAvailable: browser || undefined, mcpServers, machineInstructions: machineInstructions.content,
        credentialReference: localCredentialReference(runId, account.provider === 'openai-codex' ? credential.accountId : undefined),
        selection: { provider: account.provider, modelId, thinkingLevel: session.thinkingLevel, fastMode: session.fastMode,
          baseUrl: account.baseUrl, config: account.config } });
    } catch (error) {
      this.setError(session, (error as Error).message);
      if (session.runId) this.interrupt(session, session.error);
      throw error as Error;
    } finally { session.busy = false; this.publish(session); }
  }
  async continueTask(task: TaskSession, mode: 'continue' | 'retry' = 'continue'): Promise<void> {
    this.open(task); const session = this.session(task.id); await this.load(session); this.assertIdle(session, true);
    if (session.record.resume?.paused) { await this.resume(session); return; }
    if (!['failed', 'interrupted'].includes(session.snapshot.status)) throw new Error(localized($r('app.string.agent_no_interrupted_task_is_available_to_continue_189')));
    await this.send(task, true, undefined, mode);
  }
  stop(taskId: string): void {
    const session = this.sessions.get(taskId); const runId = session?.runId;
    if(!session)return;
    session.browserRunId = ''; session.browserContinuation = undefined; session.browserResume = undefined;
    session.record.resume=undefined;session.record.abortPending=true;session.pausing=false;try{this.store.save(session.record);}catch(_){this.setErrorResource(session, $r('app.string.agent_could_not_save_stop_state_check_available_storage_400'));}
    if(!runId){this.publish(session);if(this.engineReady)this.stopPending(session);return;}
    session.stopping = true; this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId); this.publish(session);
    this.sendCommand({ kind: 'stop', taskId, runId }).catch(() => this.interrupt(session, localized($r('app.string.agent_on_device_execution_stopped_401'))));
    setTimeout(() => {
      if (session.runId !== runId) return;
      this.interrupt(session, localized($r('app.string.agent_on_device_execution_stopped_query_results_for_any_unconfirmed_402'))); this.restart?.();
    }, 3000);
  }
  private stopPending(session: LocalSession): void {
    if (session.busy || session.stopping || session.runId || !session.record.abortPending || !this.engineReady) return;
    session.stopping = true; session.busy = true; this.publish(session);
    const cancel = async (): Promise<void> => {
      await session.toolQueue.catch(() => {});
      const value = await this.accessSession(session, undefined, undefined, { stopOnly: true });
      this.applyView(session, value, 'refresh'); this.setError(session, '');
    };
    cancel().catch((error: Error) => { this.setError(session, error.message); }).finally(() => {
      session.stopping = false; session.busy = false; this.publish(session);
    });
  }
  assertCanForget(taskId: string): void { const session = this.sessions.get(taskId); if (session) this.assertIdle(session); }
  async forget(taskId: string): Promise<void> {
    this.assertCanForget(taskId); this.cancelTitle(taskId); this.cancelPromptSuggestion(taskId);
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
    this.setError(session, '');
    session.stopping = false; session.busy = false;
    try { this.store.save(session.record); } catch (_) { this.setErrorResource(session, $r('app.string.agent_execution_stopped_but_history_could_not_be_saved_check_403')); }
    this.publish(session);
  }
  private async executeBrowser(request: LocalBrowserRequest, current: () => boolean,
    continuation?: LocalBrowserContinuation, restoredTab?: RetainedBrowserTab): Promise<string> {
    const result = await LocalBrowserRuntime.call('', request, current, continuation, restoredTab);
    if (request.action !== 'screenshot') return JSON.stringify(result);
    if (!result.png || result.png.length > 900000) throw new Error('The screenshot is too large. Reduce the browser pane size and try again.');
    const image: LocalBrowserImage = { type: 'image', mimeType: 'image/png', data: result.png };
    const output: LocalBrowserImageResult = { content: [image] };
    return JSON.stringify(output);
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
    const titleJob = this.naming.get(packet.taskId ?? '');
    const sideJob = this.naming.get('side:' + (packet.taskId ?? ''));
    const naming = sideJob?.runId === packet.runId ? sideJob :
      titleJob?.runId === packet.runId ? titleJob : this.naming.get('suggestion:' + (packet.taskId ?? ''));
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
        if (!packet.type || !packet.data || !['message.delta', 'message.completed', 'tool.started', 'tool.completed',
          'artifact.presented', 'run.completed', 'run.failed', 'run.stopped'].includes(packet.type)) return;
        this.event(session, runId, packet.type, packet.data);
        if (packet.type === 'run.completed') session.execution = { status: 'idle', requestStatus: 'done' };
        else if (packet.type === 'run.failed') session.execution = { status: 'failed', requestStatus: 'unanswered', reason: packet.data.message };
        else if (packet.type === 'run.stopped') session.execution = { status: 'interrupted', requestStatus: 'unanswered', reason: 'aborted' };
        if (packet.type !== 'message.delta') { this.publish(session); }
        else if (session.publishTimer === -1) session.publishTimer = setTimeout(() => this.publish(session), 50);
        if (!session.runId) {
          this.http.cancelRun(runId); this.mcpHttp.cancelRun(runId); session.stopping = false; session.record.resume=undefined;
          session.browserRunId = ''; session.browserContinuation = undefined; session.browserResume = undefined;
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
        if (!session.record.resume?.replaceEntryId || !packet.context || packet.context.length > 8 * 1024 * 1024) throw new Error(localized($r('app.string.agent_invalid_message_edit_confirmation_404')));
        const value = JSON.parse(packet.context) as LocalDurableView;
        if (!value.messages || !value.messages.every(validAgentMessage) || !value.history || !validAgentHistory(value.history, false)) throw new Error(localized($r('app.string.agent_invalid_edited_history_405')));
        session.snapshot.messages = value.messages; session.snapshot.history = value.history;
        session.sideMessages = value.sideMessages ?? [];
        this.publish(session, '', session.record.resume.replaceEntryId); await reply();
      } else if (packet.kind === 'projection') {
        if (typeof packet.context !== 'string' || packet.context.length > 8 * 1024 * 1024) throw new Error(localized($r('app.string.agent_session_display_records_are_too_large_377')));
        const patch = JSON.parse(packet.context) as LocalHistoryPatch;
        if (!patch || !Array.isArray(patch.messages) || !patch.messages.every(validAgentMessage) || !patch.history || !validAgentHistory(patch.history, false) ||
          !this.validExecution(patch.execution) || new Set(patch.messages.map((message: AgentMessage) => message.id)).size !== patch.messages.length) throw new Error(localized($r('app.string.agent_invalid_session_display_records_378')));
        if (patch.sideMessages) session.sideMessages = patch.sideMessages;
        applyLocalHistoryPatch(session.snapshot, patch); session.execution = patch.execution; this.publish(session); await reply();
      } else if (packet.kind === 'tool.committed') {
        if (!packet.toolCallId || !/^durable-[1-9]\d*$/.test(packet.toolCallId)) throw new Error(localized($r('app.string.agent_invalid_operation_receipt_id_406')));
        session.record.receipts = session.record.receipts.filter((receipt: LocalToolReceipt) => receipt.id !== packet.toolCallId);
        this.store.save(session.record); await reply();
      } else if (packet.kind === 'tool.lookup') {
        await reply(JSON.stringify(session.record.receipts.find((receipt: LocalToolReceipt) => receipt.id === packet.toolCallId) ?? null));
      } else if (packet.kind === 'tool.begin' || packet.kind === 'tool.end') {
        if (!packet.name || !/^mcp__[a-z0-9_]+__[A-Za-z0-9_]+$/.test(packet.name) || !packet.toolCallId || packet.toolCallId.length > 200) throw new Error(localized($r('app.string.agent_invalid_mcp_receipt_407')));
        let receipt = session.record.receipts.find((value: LocalToolReceipt) => value.id === packet.toolCallId);
        if (packet.kind === 'tool.begin') {
          if (session.stopping || session.pausing || !this.executable()) throw new Error(localized($r('app.string.agent_execution_stopped_408')));
          if (receipt) throw new Error(localized($r('app.string.agent_an_execution_receipt_already_exists_for_this_mcp_tool_409')));
          receipt = { id: packet.toolCallId, state: 'started' }; session.record.receipts.push(receipt);
        } else {
          if (!receipt || receipt.state !== 'started' || typeof packet.result !== 'string' || packet.result.length > 900000) throw new Error(localized($r('app.string.agent_invalid_mcp_result_410')));
          receipt.state = 'completed'; receipt.result = packet.result; receipt.error = packet.error === true;
        }
        this.store.save(session.record); await reply();
      } else if (packet.kind === 'tool.cancel') {
        const call = session.cancelableCalls.get(packet.id ?? '');
        if (call) call.cancelled = true;
      } else if (packet.kind === 'tool') {
        const shell = packet.name === LOCAL_WORKSPACE_SHELL_TOOL ? this.localShell : undefined;
        const browser = packet.name === DEVICE_BROWSER_TOOL;
        if (packet.name === LOCAL_WORKSPACE_SHELL_TOOL && (!packet.id || !shell?.available())) {
          await reply('', localized($r('app.string.workspace_local_shell_unavailable'))); return;
        }
        const callId = packet.id ?? '';
        const restoredBrowser = session.browserResume;
        const browserAllowed = (): boolean => session.browserRunId === runId && appArkWebAvailable() &&
          (this.foreground || (LocalBrowserRuntime.backgroundAllowed() && session.browserContinuation?.current('', taskId) === true)) &&
          LocalBrowserRuntime.available('', taskId, session.browserContinuation);
        const request: LocalBrowserRequest | undefined = browser && packet.args?.action ? {
          id: callId, requestId: runId, sessionId: taskId, action: packet.args.action, url: packet.args.url, ref: packet.args.ref
        } : undefined;
        if (browser && !browserAllowed()) { await reply('', 'The built-in browser is unavailable for this run. Return to its chat to use the browser.'); return; }
        if (browser && (!validLocalBrowserRequest(request) || !/^durable-[1-9]\d*$/.test(packet.toolCallId ?? ''))) {
          await reply('', 'The browser request is invalid. Use an HTTP or HTTPS URL for open, or a current snapshot reference for click.'); return;
        }
        const cancelable: LocalCancelableCall | undefined = shell || browser ? { cancelled: false } : undefined;
        if (cancelable) {
          if (session.cancelableCalls.has(callId)) return;
          session.cancelableCalls.set(callId, cancelable);
        }
        const active = (): boolean => !session.stopping && !session.pausing && session.runId === runId &&
          this.executable() && cancelable?.cancelled !== true && (!browser || browserAllowed());
        const operation = async (): Promise<void> => {
          if (!active()) { await reply('', localized($r('app.string.agent_execution_stopped_408'))); return; }
          if (!packet.toolCallId || !packet.name || !packet.args || (!shell && !browser && !this.tools)) {
            await reply('', localized($r('app.string.agent_invalid_app_tool_request_411'))); return;
          }
          const previous = session.record.receipts.find((r: LocalToolReceipt) => r.id === packet.toolCallId);
          if (previous && (previous.state === 'completed' || findCapabilityDefinition(packet.name)?.readOnly !== true)) {
            await reply(previous.result ?? '', previous.state === 'started' ? localized($r('app.string.agent_the_result_of_this_operation_is_unconfirmed_query_it_412')) : previous.error ? previous.result ?? localized($r('app.string.agent_tool_execution_failed_413')) : ''); return;
          }
          if (browser && restoredBrowser && !restoredBrowser.inspected && request?.action !== 'snapshot') {
            await reply('', 'Take a fresh snapshot of the original tab before continuing. Do not repeat earlier actions without checking the page.'); return;
          }
          const receipt: LocalToolReceipt = previous ?? { id: packet.toolCallId, state: 'started' };
          if (!previous) session.record.receipts.push(receipt);
          this.store.save(session.record);
          try {
            const result = browser ? await this.executeBrowser(request!, active, session.browserContinuation, restoredBrowser?.tab) :
              shell ? await shell.execute(packet.args, active) :
              await this.tools!(packet.name, packet.args, taskId, taskId + ':' + packet.toolCallId);
            if (result.length > 1024 * 1024) throw new Error(localized($r('app.string.agent_tool_result_is_too_large_narrow_the_query_and_414')));
            receipt.result = result; receipt.state = 'completed'; this.store.save(session.record);
            if (browser && restoredBrowser && request?.action === 'snapshot' && active()) restoredBrowser.inspected = true;
            await reply(receipt.result);
          } catch (error) { await reply('', (error as Error).message); }
        };
        const running = session.scheduler.submit(!shell && !browser && findCapabilityDefinition(packet.name ?? '')?.readOnly === true, operation);
        session.toolQueue = Promise.all([session.toolQueue.catch(() => {}), running]).then(() => {});
        try { await running; } finally { if (cancelable) session.cancelableCalls.delete(callId); }
      } else if (packet.kind === 'mcp.http') {
        await this.mcpHttp.request(packet, (command: LocalAgentCommand) => { this.sendCommand(command).catch(() => {}); },
          (): boolean => !session.stopping && !session.pausing && this.executable() && session.runId === runId);
      } else if (packet.kind === 'mcp.http.cancel' && packet.id?.startsWith(runId + '-http-mcp-')) {
        this.mcpHttp.cancel(packet.id);
      } else if (packet.kind === 'http') {
        if (session.stopping || session.pausing || !this.executable() || !session.account) throw new Error(localized($r('app.string.agent_execution_stopped_408')));
        const account = (await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo) => value.id === session.accountId);
        if (!account || account.updatedAt !== session.account.updatedAt) throw new Error(localized($r('app.string.agent_model_configuration_changed_send_again_415')));
        const credential = await AgentAccountRuntime.credentialForConnection(account.id);
        if (session.stopping || session.runId !== runId) return;
        try {
          await this.http.request(packet, account, credential, (value: LocalAgentCommand) => { this.sendCommand(value).catch(() => {}); });
        } finally { credential.apiKey = ''; }
      } else if (packet.kind === 'http.cancel' && packet.id?.startsWith(runId + '-http-')) this.http.cancel(packet.id);
    } catch (error) {
      const message = (error as Error).message || localized($r('app.string.agent_on_device_agent_operation_failed_416'));
      if (packet.kind === 'http' || packet.kind === 'mcp.http') await this.sendCommand({ kind: 'http.error', taskId, runId, id: packet.id, error: message });
      else if (packet.id) await reply('', message);
      else this.interrupt(session, message);
    }
  }
}
