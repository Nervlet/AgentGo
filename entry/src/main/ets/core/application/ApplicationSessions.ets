import { util } from '@kit.ArkTS';
import { AgentRuntime, AgentView } from '../agent/AgentRuntime';
import { AgentTurnChanges } from '../agent/AgentProtocol';
import { AgentContentBlock, AgentMessage, AgentHistory, AgentImageInput, AgentQueuedMessage, AgentQueueMode, AgentNavigation, AgentDetail } from '../agent/AgentProtocol';
import { LocalAgentRuntime } from '../agent/local/LocalAgentRuntime';
import { HostProfile } from '../ssh/HostProfile';
import { PersistedWorkbench, TaskSession, isGlobalTask } from '../workspace/WorkbenchModels';
import { copyTaskSession } from '../workspace/WorkbenchManagement';
import { TaskAttachment, attachmentDraftFromPrompt, attachmentsFromHistoryImages } from '../workspace/TaskAttachment';
import { sessionDeletionPending } from '../workspace/SessionDeletion';

export type SessionHistoryDirection = 'before' | 'after' | 'latest' | 'around';
export interface ApplicationSessionArgs {
  sessionId?: string; direction?: string; entryId?: string; detailRef?: string; field?: string;
  offset?: number; limit?: number; expectedRevision?: string; prompt?: string; queueMode?: string; requestId?: string;
}
export interface ApplicationSessionContext {
  snapshot: () => PersistedWorkbench;
  ready: () => boolean;
  /** Protect a selected input from concurrent upload, editing or context replacement. */
  beforeInput: (sessionId: string) => void | Promise<void>;
  send: (task: TaskSession, operation: () => Promise<void>, completionGuard?: () => boolean) => Promise<void>;
}
interface SessionContentSummary {
  type: string; detailRef?: string; text?: string; toolCallId?: string; toolName?: string;
  input?: string; output?: string; status?: string; mimeType?: string;
}
interface SessionMessageSummary {
  id: string; piEntryId?: string; role: string; text: string; status?: string; createdAt: string;
  content?: SessionContentSummary[]; images?: AgentImageInput[];
}
interface SessionHistoryResult {
  sessionId: string; title: string; status: string; connected: boolean; history?: AgentHistory;
  busy: boolean; activeRunId?: string | null; pendingOperation?: boolean; capabilities: string[];
  messages: SessionMessageSummary[]; queue: AgentQueuedMessage[]; nextOffset?: number; totalLoaded: number;
}
const CONTINUE_SESSION_PROMPT: string = 'Continue the unfinished task from the previous turn. Preserve completed work. First check any unconfirmed tool or remote-task results, then complete the remaining steps without repeating completed actions.';
export class ApplicationSessionInteractionError extends Error {
  sessionId: string;
  phase: string;
  constructor(sessionId: string, phase: string) {
    super('请在原生会话页完成 SSH 信任或认证，然后重试此操作');
    this.sessionId = sessionId; this.phase = phase;
  }
}

/** UI actions and CodeMode use the same supported session runtime operations. */
export class ApplicationSessions {
  private context: ApplicationSessionContext;
  constructor(context: ApplicationSessionContext) { this.context = context; }
  private async send(task: TaskSession, operation: () => Promise<void>, completionGuard?: () => boolean): Promise<void> {
    await this.context.send(task, async (): Promise<void> => {
      const checked = this.context.beforeInput(task.id); if (checked) await checked;
      await operation();
    }, completionGuard);
  }
  private task(id: string | undefined): TaskSession {
    if (!this.context.ready()) throw new Error('工作台尚未就绪');
    if (!id) throw new Error('请指定会话 ID');
    const task = this.context.snapshot().tasks.find((item: TaskSession) => item.id === id);
    if (!task) throw new Error('指定会话不存在，请先列出会话');
    if (sessionDeletionPending(id, task)) throw new Error('此会话删除未完成，请继续清理');
    return task;
  }
  private host(task: TaskSession): HostProfile {
    if (isGlobalTask(task)) throw new Error('手机全局会话不支持此操作，请指定项目会话');
    const host = this.context.snapshot().hosts.find((item: HostProfile) => item.id === task.hostId && !item.removed);
    if (!host) throw new Error('指定项目或连接不可用');
    return host;
  }
  private view(task: TaskSession): AgentView {
    return isGlobalTask(task) ? LocalAgentRuntime.manager().view(task.id) : AgentRuntime.manager().view(task.id);
  }
  private input(task: TaskSession, sourceId: string): void {
    if (task.id === sourceId) throw new Error('当前助手不能修改自身正在执行的会话');
    if (task.archived) throw new Error('请先恢复归档会话');
    if (task.forkDraft || (task.forkOrigin && !task.forkOrigin.contextReady)) throw new Error('请先完成或取消分支草稿');
  }
  private async connect(task: TaskSession): Promise<void> {
    if (isGlobalTask(task)) LocalAgentRuntime.manager().open(task);
    else {
      const manager = AgentRuntime.manager(), host = this.host(task), current = manager.view(task.id);
      if (!current.connected && !host.credentialId) throw new ApplicationSessionInteractionError(task.id, 'auth');
      if (current.sshState?.requiresInteraction) throw new ApplicationSessionInteractionError(task.id, current.sshState.phase);
      let rejectInteraction: (error: ApplicationSessionInteractionError) => void = (_error: ApplicationSessionInteractionError): void => {};
      const interaction = new Promise<void>((_resolve, reject) => { rejectInteraction = reject; });
      const listener = (view: AgentView): void => {
        if (view.taskId === task.id && view.sshState?.requiresInteraction)
          rejectInteraction(new ApplicationSessionInteractionError(task.id, view.sshState.phase));
      };
      manager.subscribe(listener);
      try { await Promise.race<void>([manager.connect(task, host), interaction]); }
      finally { manager.unsubscribe(listener); }
    }
  }
  async loadHistory(sessionId: string, direction: SessionHistoryDirection, entryId?: string): Promise<void> {
    const task = this.task(sessionId); await this.connect(task);
    if (direction === 'around' && !entryId) throw new Error('请指定历史消息位置');
    if (isGlobalTask(task)) await LocalAgentRuntime.manager().loadHistory(sessionId, direction, entryId);
    else await AgentRuntime.manager().loadHistory(sessionId, direction, entryId);
  }
  async navigation(sessionId: string): Promise<AgentNavigation> {
    const task = this.task(sessionId); await this.connect(task);
    return isGlobalTask(task) ? LocalAgentRuntime.manager().readNavigation(sessionId) : AgentRuntime.manager().readNavigation(sessionId);
  }
  async detail(sessionId: string, detailRef: string, field: string, offset: number): Promise<AgentDetail> {
    const task = this.task(sessionId); await this.connect(task);
    return isGlobalTask(task) ? LocalAgentRuntime.manager().readDetail(sessionId, detailRef, field, offset) :
      AgentRuntime.manager().readDetail(sessionId, detailRef, field, offset);
  }
  async changes(sessionId: string, turnId?: string, path?: string): Promise<AgentTurnChanges> {
    const task = this.task(sessionId);
    if (isGlobalTask(task)) throw new Error('手机会话尚未记录本轮文件快照');
    await this.connect(task);
    return AgentRuntime.manager().readChanges(sessionId, turnId, path);
  }
  async submit(task: TaskSession, sourceId: string = '', preserveDraft: boolean = false, completionGuard?: () => boolean): Promise<void> {
    const current = this.task(task.id); this.input(current, sourceId);
    if (!task.draft.trim() && !task.attachments?.some((file: TaskAttachment) => file.status === 'ready')) return;
    if (current.hostId !== task.hostId || current.directory !== task.directory) throw new Error('会话环境已变化，请刷新后重试');
    const view = this.view(current);
    if (view.busy || view.pendingOperation || view.snapshot?.activeRunId || current.status === 'running') throw new Error('此会话正在执行，请等待结束或使用消息队列');
    await this.send(task, async (): Promise<void> => {
      await this.connect(current);
      if (isGlobalTask(current)) await LocalAgentRuntime.manager().send(task, preserveDraft);
      else await AgentRuntime.manager().send(task, this.host(current), preserveDraft);
    }, completionGuard);
  }
  async enqueue(task: TaskSession, mode: AgentQueueMode, sourceId: string = '', completionGuard?: () => boolean): Promise<void> {
    const current = this.task(task.id); this.input(current, sourceId); const host = this.host(current);
    if (task.hostId !== current.hostId || task.directory !== current.directory) throw new Error('会话环境已变化，请刷新后重试');
    await this.send(task, async (): Promise<void> => { await this.connect(current); await AgentRuntime.manager().enqueue(task, host, mode); }, completionGuard);
  }
  async cancelQueued(sessionId: string, requestId: string, sourceId: string = ''): Promise<void> {
    const task = this.task(sessionId); this.input(task, sourceId); this.host(task);
    const checked = this.context.beforeInput(sessionId); if (checked) await checked;
    await this.connect(task); await AgentRuntime.manager().cancelQueued(sessionId, requestId);
  }
  async compact(sessionId: string, sourceId: string = ''): Promise<void> {
    const task = this.task(sessionId); this.input(task, sourceId); this.host(task);
    const checked = this.context.beforeInput(sessionId); if (checked) await checked;
    await this.connect(task);
    await AgentRuntime.manager().compact(sessionId);
  }
  async continueSession(sessionId: string, sourceId: string = '', completionGuard?: () => boolean): Promise<void> {
    const task = this.task(sessionId); this.input(task, sourceId);
    const request = copyTaskSession(task); request.attachments = []; request.draft = CONTINUE_SESSION_PROMPT;
    await this.send(request, async (): Promise<void> => {
      await this.connect(task);
      if (isGlobalTask(task)) await LocalAgentRuntime.manager().continueTask(request);
      else await AgentRuntime.manager().continueTask(request, this.host(task));
    }, completionGuard);
  }
  async retry(sessionId: string, sourceId: string = '', completionGuard?: () => boolean): Promise<void> {
    const task = this.task(sessionId); this.input(task, sourceId);
    const intent = copyTaskSession(task), message = this.view(task).snapshot?.messages.filter((item: AgentMessage) => item.role === 'user').pop();
    if (message) intent.draft = attachmentDraftFromPrompt(message.text, message.images);
    await this.send(intent, () => this.retryConnected(task), completionGuard);
  }
  private async retryConnected(task: TaskSession): Promise<void> {
    await this.connect(task);
    const view = this.view(task);
    if (view.busy || view.pendingOperation || view.snapshot?.activeRunId || view.snapshot?.history?.after ||
      !view.capabilities.includes('session.edit')) throw new Error('请在最新历史且任务结束后重试消息');
    const message = view.snapshot?.messages.filter((item: AgentMessage) => item.role === 'user').pop();
    if (!message?.piEntryId) throw new Error('最新用户消息暂不可重试，请先同步历史');
    const request = copyTaskSession(task); request.draft = attachmentDraftFromPrompt(message.text, message.images); request.attachments = [];
    if (!isGlobalTask(task)) {
      const host = this.host(task);
      request.attachments = attachmentsFromHistoryImages(message.images, host, task.directory, (): string => util.generateRandomUUID());
      await AgentRuntime.manager().send(request, host, true, undefined, undefined, message.piEntryId);
    } else await LocalAgentRuntime.manager().send(request, true, message.piEntryId);
  }
  async execute(name: string, args: ApplicationSessionArgs, sourceId: string = ''): Promise<string> {
    try { return await this.dispatch(name, args, sourceId); }
    catch (error) {
      if (error instanceof ApplicationSessionInteractionError) return JSON.stringify({ sessionId: error.sessionId,
        applied: false, requiresInteraction: true, phase: error.phase, message: error.message });
      throw error as Error;
    }
  }
  private async dispatch(name: string, args: ApplicationSessionArgs, sourceId: string): Promise<string> {
    const task = this.task(args.sessionId);
    if (name === 'read_session_history') {
      const direction = args.direction ?? 'latest';
      if (direction === 'current') {
        if (!this.view(task).snapshot) throw new Error('请先读取最新历史，再分页读取当前已加载记录');
      } else await this.loadHistory(task.id, direction as SessionHistoryDirection, args.entryId);
      const view = this.view(task), messages = view.snapshot?.messages ?? [];
      const offset = args.offset ?? 0, limit = args.limit ?? 30;
      const result: SessionHistoryResult = { sessionId: task.id, title: task.title, status: view.snapshot?.status ?? task.status,
        connected: view.connected, busy: view.busy, activeRunId: view.snapshot?.activeRunId, pendingOperation: view.pendingOperation,
        capabilities: view.capabilities, history: view.snapshot?.history, queue: view.queue.slice(-50).map((entry: AgentQueuedMessage): AgentQueuedMessage => ({
          requestId: entry.requestId, runId: entry.runId, mode: entry.mode, status: entry.status, prompt: entry.prompt.slice(0, 2000),
          messageId: entry.messageId, error: entry.error?.slice(0, 2000), images: entry.images })), totalLoaded: messages.length,
        nextOffset: offset + limit < messages.length ? offset + limit : undefined,
        messages: messages.slice(offset, offset + limit).map((message: AgentMessage): SessionMessageSummary => ({
          id: message.id, piEntryId: message.piEntryId, role: message.role, text: message.text.slice(0, 8000),
          status: message.status, createdAt: message.createdAt, images: message.images,
          content: message.content?.slice(0, 100).map((block: AgentContentBlock): SessionContentSummary => ({ type: block.type, detailRef: block.detailRef,
            text: block.text?.slice(0, 2000), toolCallId: block.toolCallId, toolName: block.toolName, input: block.input?.slice(0, 2000),
            output: block.output?.slice(0, 2000), status: block.status, mimeType: block.mimeType })) })) };
      return JSON.stringify(result);
    }
    if (name === 'read_session_navigation') {
      const value = await this.navigation(task.id);
      if (args.expectedRevision !== undefined && args.expectedRevision !== value.revision) throw new Error('会话历史已变化，请重新读取目录');
      const offset = args.offset ?? 0, limit = args.limit ?? 100;
      return JSON.stringify({ sessionId: task.id, revision: value.revision, total: value.total,
        anchors: value.anchors.slice(offset, offset + limit), nextOffset: offset + limit < value.anchors.length ? offset + limit : undefined });
    }
    if (name === 'read_session_detail') return JSON.stringify(await this.detail(task.id, args.detailRef!, args.field ?? 'output', args.offset ?? 0));
    if (name === 'submit_session_message') {
      if (!args.prompt?.trim()) throw new Error('请输入任务内容');
      const request = copyTaskSession(task); request.draft = args.prompt!; request.attachments = [];
      await this.submit(request, sourceId, true);
    } else if (name === 'enqueue_session_message') {
      const request = copyTaskSession(task); request.draft = args.prompt!; request.attachments = [];
      await this.enqueue(request, (args.queueMode ?? 'followUp') as AgentQueueMode, sourceId);
    } else if (name === 'cancel_session_queued_message') await this.cancelQueued(task.id, args.requestId!, sourceId);
    else if (name === 'compact_session') await this.compact(task.id, sourceId);
    else if (name === 'continue_session') await this.continueSession(task.id, sourceId);
    else if (name === 'retry_session') await this.retry(task.id, sourceId);
    else throw new Error('未知会话操作');
    return JSON.stringify({ sessionId: task.id, applied: true, status: this.view(task).snapshot?.status ?? task.status });
  }
}
