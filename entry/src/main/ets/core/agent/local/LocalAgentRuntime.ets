import { MachineInstructionsRuntime } from '../../instructions/MachineInstructionsRuntime';
import { resolveInstructionsTarget } from '../../instructions/MachineInstructionsModels';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { TaskSession, isGlobalTask } from '../../workspace/WorkbenchModels';
import { AgentView, AgentViewListener } from '../AgentRuntime';
import { AgentAccountInfo, agentProviderModels, agentSessionModelId, agentModelThinkingLevel } from '../AgentAccount';
import { AgentAccountRuntime } from '../AgentAccountRuntime';
import { AgentEvent, AgentEventData } from '../AgentProtocol';
import { applyAgentEvent } from '../AgentState';
import { LocalAgentPacket, LocalAgentCommand, LocalAgentRecord, LocalToolExecutor, LocalToolReceipt } from './LocalAgentProtocol';
import { LocalAgentStore } from './LocalAgentStore';
import { LocalAgentHttp } from './LocalAgentHttp';
import { supportsLocalProvider } from './LocalModelPolicy';
import { localCredentialReference } from './LocalCredentialReference';
class LocalSession {
  record: LocalAgentRecord; busy: boolean = false; error: string = ''; stopping: boolean = false;
  account?: AgentAccountInfo; publishTimer: number = -1;
  constructor(record: LocalAgentRecord) { this.record = record; }
}
export class LocalAgentRuntime {
  private static current?: LocalAgentRuntime;
  private store: LocalAgentStore;
  private sessions: Map<string, LocalSession> = new Map<string, LocalSession>();
  private listeners: Set<AgentViewListener> = new Set<AgentViewListener>();
  private sender?: (command: LocalAgentCommand) => Promise<void>;
  private engineReady: boolean = false;
  private restart?: () => void;
  private foreground: boolean = true;
  private tools?: LocalToolExecutor;
  private http: LocalAgentHttp = new LocalAgentHttp();
  private toolQueue: Promise<void> = Promise.resolve();
  private constructor(context: common.UIAbilityContext) { this.store = new LocalAgentStore(context); }
  static configure(context: common.UIAbilityContext): void { if (!LocalAgentRuntime.current) LocalAgentRuntime.current = new LocalAgentRuntime(context); }
  static manager(): LocalAgentRuntime { if (!LocalAgentRuntime.current) throw new Error('手机 Agent 尚未初始化'); return LocalAgentRuntime.current; }
  setTools(executor: LocalToolExecutor): void { this.tools = executor; }
  attach(sender: (command: LocalAgentCommand) => Promise<void>, restart: () => void): void { this.sender = sender; this.restart = restart; this.engineReady = false; }
  retryEngine(): void { if (!this.engineReady) this.restart?.(); }
  detach(): void {
    this.engineReady = false; this.sender = undefined;
    this.sessions.forEach((session: LocalSession) => { if (session.record.snapshot.activeRunId) this.interrupt(session, '手机执行环境已关闭，可继续发送消息'); this.publish(session); });
  }
  setForeground(active: boolean): void {
    this.foreground = active;
    if (!active) this.sessions.forEach((session: LocalSession) => { if (session.record.snapshot.activeRunId) this.stop(session.record.taskId); });
  }
  open(task: TaskSession): AgentView {
    if (!isGlobalTask(task)) throw new Error('此会话不是全局会话');
    if (!this.sessions.has(task.id)) {
      const saved = this.store.load(task.id);
      if (!saved && task.messages.length > 0) throw new Error('全局会话上下文文件缺失，已有聊天记录已保留，请新建会话');
      const record: LocalAgentRecord = saved ?? { version: 1, taskId: task.id, accountId: '', modelId: '', thinkingLevel: '', context: '[]', receipts: [],
        snapshot: { sessionId: task.id, cwd: '', projectId: '', title: task.title, status: 'idle', activeRunId: null,
          latestSeq: 0, updatedAt: new Date().toISOString(), messages: [] } };
      const session = new LocalSession(record); this.sessions.set(task.id, session);
      if (record.snapshot.activeRunId) this.interrupt(session, '上次手机执行已中断。历史已保留，请先核对未确认操作的结果。');
    }
    return this.view(task.id);
  }
  view(taskId: string): AgentView {
    const session = this.sessions.get(taskId); const record = session?.record;
    return { taskId, connected: this.engineReady, busy: session?.busy ?? false,
      status: session?.stopping ? '正在停止' : record?.snapshot.activeRunId ? '正在手机执行' : this.engineReady ? '手机 Agent 已就绪' : '正在准备手机 Agent',
      error: session?.error || record?.snapshot.lastError?.message || '', accountId: record?.accountId ?? '', modelId: record?.modelId ?? '', thinkingLevel: record?.thinkingLevel ?? '',
      snapshot: record?.snapshot, tools: [], capabilities: ['app.tools'], queue: [],
      sshState: { phase: 'idle', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 } };
  }
  subscribe(listener: AgentViewListener): void { this.listeners.add(listener); }
  unsubscribe(listener: AgentViewListener): void { this.listeners.delete(listener); }
  private publish(session: LocalSession, acceptedPrompt: string = ''): void {
    if (session.publishTimer !== -1) { clearTimeout(session.publishTimer); session.publishTimer = -1; }
    const view = this.view(session.record.taskId); if (acceptedPrompt) view.acceptedPrompt = acceptedPrompt;
    this.listeners.forEach((listener: AgentViewListener) => listener(view));
  }
  private async sendCommand(command: LocalAgentCommand): Promise<void> {
    if (!this.sender || !this.engineReady) throw new Error('手机 Agent 尚未就绪，请稍后重试');
    await this.sender(command);
  }
  private session(id: string): LocalSession { const session = this.sessions.get(id); if (!session) throw new Error('全局会话未打开'); return session; }
  async selectModel(taskId: string, accountId: string, modelId: string, thinkingLevel?: string): Promise<void> {
    const session = this.session(taskId); this.assertIdle(session);
    const account = (await AgentAccountRuntime.store().list()).find((value: AgentAccountInfo) => value.id === accountId);
    this.assertIdle(session);
    if (!account || !supportsLocalProvider(account.provider)) throw new Error('该模型服务暂不支持手机执行');
    if (!agentProviderModels(account.provider).some((model) => model.id === modelId)) throw new Error('该供应商不支持此模型');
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
  }
  async send(task: TaskSession): Promise<void> {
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
      if (!agentProviderModels(account.provider).some((model) => model.id === modelId)) throw new Error('请重新选择模型');
      session.record.accountId = account.id; session.record.modelId = modelId;
      session.record.thinkingLevel = agentModelThinkingLevel(account.provider, modelId, session.record.thinkingLevel);
      session.account = account; session.stopping = false; session.record.receipts = [];
      const runId = 'local-' + util.generateRandomUUID();
      this.event(session, runId, 'run.started', { prompt });
      this.store.save(session.record); this.publish(session, prompt);
      await this.sendCommand({ kind: 'start', taskId: task.id, runId, prompt, context: session.record.context,
        machineInstructions: machineInstructions.content, credentialReference: localCredentialReference(runId, credential.accountId),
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
    if (!session || !runId) return;
    session.stopping = true; this.http.cancelRun(runId); this.publish(session);
    this.sendCommand({ kind: 'stop', taskId, runId }).catch(() => this.interrupt(session, '手机执行已停止'));
    setTimeout(() => { if (session.record.snapshot.activeRunId === runId) this.interrupt(session, '手机执行已停止；未确认的操作请先查询结果'); }, 3000);
  }
  assertCanForget(taskId: string): void { const session = this.sessions.get(taskId); if (session) this.assertIdle(session); }
  forget(taskId: string): void { this.assertCanForget(taskId); this.store.remove(taskId); this.sessions.delete(taskId); }
  private event(session: LocalSession, runId: string, type: string, data: AgentEventData): void {
    const event: AgentEvent = { sessionId: session.record.taskId, runId, seq: session.record.snapshot.latestSeq + 1, type, time: new Date().toISOString(), data };
    session.record.snapshot = applyAgentEvent(session.record.snapshot, event);
  }
  private interrupt(session: LocalSession, message: string): void {
    const runId = session.record.snapshot.activeRunId; if (!runId) return;
    this.http.cancelRun(runId); this.event(session, runId, 'run.interrupted', { message, code: 'LOCAL_INTERRUPTED' });
    session.stopping = false; session.busy = false;
    try { this.store.save(session.record); } catch (_) { session.error = '执行已停止，但历史保存失败，请检查存储空间'; }
    this.publish(session);
  }
  receive(raw: string): void { this.handle(raw).catch(() => {}); }
  private async handle(raw: string): Promise<void> {
    if (raw.length > 10 * 1024 * 1024) return;
    const packet = JSON.parse(raw) as LocalAgentPacket;
    if (packet.kind === 'ready') { this.engineReady = true; this.sessions.forEach((s: LocalSession) => this.publish(s)); return; }
    const session = this.sessions.get(packet.taskId ?? ''); const runId = packet.runId ?? '';
    if (!session || !runId || session.record.snapshot.activeRunId !== runId) return;
    const taskId = session.record.taskId;
    const reply = (result: string = '', error: string = ''): Promise<void> => this.sendCommand({ kind: 'reply', taskId, runId, id: packet.id, result, error });
    try {
      if (packet.kind === 'event') {
        if (!packet.type || !packet.data || !['message.delta', 'message.completed', 'tool.started', 'tool.completed', 'run.completed', 'run.failed', 'run.stopped'].includes(packet.type)) return;
        this.event(session, runId, packet.type, packet.data);
        if (packet.type !== 'message.delta') { this.store.save(session.record); this.publish(session); }
        else if (session.publishTimer === -1) session.publishTimer = setTimeout(() => this.publish(session), 50);
        if (!session.record.snapshot.activeRunId) { this.http.cancelRun(runId); session.stopping = false; }
      } else if (packet.kind === 'checkpoint') {
        if (typeof packet.context !== 'string' || packet.context.length > 4 * 1024 * 1024 || !Array.isArray(JSON.parse(packet.context))) throw new Error('全局会话上下文过大或无效');
        session.record.context = packet.context; this.store.save(session.record); await reply();
      } else if (packet.kind === 'tool') {
        const operation = async (): Promise<void> => {
          if (session.stopping || session.record.snapshot.activeRunId !== runId || !this.foreground) { await reply('', '执行已停止'); return; }
          if (!packet.toolCallId || !packet.name || !packet.args || !this.tools) { await reply('', 'App 工具请求无效'); return; }
          const previous = session.record.receipts.find((r: LocalToolReceipt) => r.id === packet.toolCallId);
          if (previous) { await reply(previous.result ?? '', previous.state === 'started' ? '此操作结果未确认，请先查询，不可重复执行' : ''); return; }
          const receipt: LocalToolReceipt = { id: packet.toolCallId, state: 'started' };
          session.record.receipts.push(receipt); this.store.save(session.record);
          try {
            const result = await this.tools(packet.name, packet.args, taskId);
            if (result.length > 1024 * 1024) throw new Error('工具结果过大，请缩小查询范围后重试');
            receipt.result = result; receipt.state = 'completed'; this.store.save(session.record);
            await reply(receipt.result);
          } catch (error) { await reply('', (error as Error).message); }
        };
        this.toolQueue = this.toolQueue.catch(() => {}).then(operation); await this.toolQueue;
      } else if (packet.kind === 'http') {
        if (session.stopping || !this.foreground || !session.account) throw new Error('执行已停止');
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
      if (packet.kind === 'http') await this.sendCommand({ kind: 'http.error', taskId, runId, id: packet.id, error: message });
      else if (packet.id) await reply('', message);
      else this.interrupt(session, message);
    }
  }
}
