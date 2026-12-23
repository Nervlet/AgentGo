import { AppIdentityRuntime } from '../identity/AppIdentityRuntime';
import { localized } from '../../shared/i18n/Localization';
import { LocalBrowserContinuation } from '../browser/LocalBrowserRuntime';
import { AgentRuntime, AgentView } from '../agent/AgentRuntime';
import { AgentTurnChanges } from '../agent/AgentProtocol';
import { AgentContentBlock, AgentMessage, AgentHistory, AgentImageInput, AgentQueuedMessage, AgentQueueMode, AgentNavigation, AgentDetail } from '../agent/AgentProtocol';
import { LocalAgentRuntime } from '../agent/local/LocalAgentRuntime';
import { HostProfile } from '../ssh/HostProfile';
import { PersistedWorkbench, TaskSession, isGlobalTask } from '../workspace/WorkbenchModels';
import { copyTaskSession } from '../workspace/WorkbenchManagement';
import { TaskAttachment } from '../workspace/TaskAttachment';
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
export class ApplicationSessionInteractionError extends Error {
  sessionId: string;
  phase: string;
  constructor(sessionId: string, phase: string) {
    super(localized($r('app.string.application_complete_ssh_trust_verification_or_authentication_in_the_native_c')));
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
    if (!this.context.ready()) throw new Error(localized($r('app.string.application_workbench_is_not_ready')));
    if (!id) throw new Error(localized($r('app.string.application_specify_a_chat_id')));
    const task = this.context.snapshot().tasks.find((item: TaskSession) => item.id === id);
    if (!task) throw new Error(localized($r('app.string.application_chat_does_not_exist_list_chats_first')));
    if (sessionDeletionPending(id, task)) throw new Error(localized($r('app.string.application_chat_deletion_is_incomplete_continue_cleanup')));
    return task;
  }
  private host(task: TaskSession): HostProfile {
    if (isGlobalTask(task)) throw new Error(localized($r('app.string.application_global_phone_chats_do_not_support_this_operation_specify_a_projec')));
    const host = this.context.snapshot().hosts.find((item: HostProfile) => item.id === task.hostId && !item.removed);
    if (!host) throw new Error(localized($r('app.string.application_project_or_connection_is_unavailable')));
    return host;
  }
  private view(task: TaskSession): AgentView {
    return isGlobalTask(task) ? LocalAgentRuntime.manager().view(task.id) : AgentRuntime.manager().view(task.id);
  }
  private input(task: TaskSession, sourceId: string = ''): void {
    if (task.id === sourceId) throw new Error(localized($r('app.string.application_the_assistant_cannot_modify_its_own_running_chat')));
    if (task.archived) throw new Error(localized($r('app.string.application_restore_the_archived_chat_first')));
    if (task.forkDraft || (task.forkOrigin && !task.forkOrigin.contextReady)) throw new Error(localized($r('app.string.application_complete_or_cancel_the_fork_draft_first')));
  }
  private async connect(task: TaskSession): Promise<void> {
    if (isGlobalTask(task)) LocalAgentRuntime.manager().open(task);
    else {
      const manager = AgentRuntime.manager();
      const host = this.host(task);
      const current = manager.view(task.id);
      if (!current.connected && host.localEnvironment !== 'hishell' && !host.credentialId) throw new ApplicationSessionInteractionError(task.id, 'auth');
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
  /** Use the same SSH trust and credential checks as history reads, without selecting the chat. */
  async prepareTitle(sessionId: string): Promise<AgentView> {
    const task = this.task(sessionId);
    this.input(task);
    if (isGlobalTask(task)) return LocalAgentRuntime.manager().openForTitle(task);
    if (!this.view(task).connected) await this.connect(task);
    const view = this.view(task);
    if (!view.connected) throw new Error(view.connectionError || localized($r('app.string.agent_agent_connection_is_no_longer_valid_150')));
    if (!view.snapshot) throw new Error(localized($r('app.string.agent_remote_session_snapshot_is_missing_161')));
    return view;
  }
  async loadHistory(sessionId: string, direction: SessionHistoryDirection, entryId?: string): Promise<void> {
    const task = this.task(sessionId); await this.connect(task);
    if (direction === 'around' && !entryId) throw new Error(localized($r('app.string.application_specify_a_history_message_location')));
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
    if (isGlobalTask(task)) throw new Error(localized($r('app.string.application_no_file_snapshot_was_recorded_for_this_turn_in_the_phone_chat')));
    await this.connect(task);
    return AgentRuntime.manager().readChanges(sessionId, turnId, path);
  }
  async submit(task: TaskSession, sourceId: string = '', preserveDraft: boolean = false, completionGuard?: () => boolean,
    browserContinuation?: LocalBrowserContinuation): Promise<void> {
    const current = this.task(task.id); this.input(current, sourceId);
    if (!task.draft.trim() && !task.attachments?.some((file: TaskAttachment) => file.status === 'ready')) return;
    if (current.hostId !== task.hostId || current.directory !== task.directory) throw new Error(localized($r('app.string.application_chat_environment_changed_refresh_and_retry')));
    const view = this.view(current);
    if (view.busy || view.pendingOperation || view.snapshot?.activeRunId || current.status === 'running') throw new Error(localized($r('app.string.application_this_chat_is_running_wait_for_it_to_finish_or_use_the_message_que')));
    await this.send(task, async (): Promise<void> => {
      await this.connect(current);
      if (!sourceId && !preserveDraft && browserContinuation) {
        if (isGlobalTask(current)) await LocalAgentRuntime.manager().send(task, false, undefined, undefined, browserContinuation);
        else await AgentRuntime.manager().send(task, this.host(current), false, undefined, undefined, undefined, browserContinuation);
      } else if (isGlobalTask(current)) await LocalAgentRuntime.manager().send(task, preserveDraft);
      else await AgentRuntime.manager().send(task, this.host(current), preserveDraft);
    }, completionGuard);
  }
  async enqueue(task: TaskSession, mode: AgentQueueMode, sourceId: string = '', completionGuard?: () => boolean): Promise<void> {
    const current = this.task(task.id); this.input(current, sourceId); const host = this.host(current);
    if (task.hostId !== current.hostId || task.directory !== current.directory) throw new Error(localized($r('app.string.application_chat_environment_changed_refresh_and_retry')));
    await this.send(task, async (): Promise<void> => { await this.connect(current); await AgentRuntime.manager().enqueue(task, host, mode); }, completionGuard);
  }
  async cancelQueued(sessionId: string, requestId: string, sourceId: string = ''): Promise<void> {
    const task = this.task(sessionId); this.input(task, sourceId); this.host(task);
    const checked = this.context.beforeInput(sessionId); if (checked) await checked;
    await this.connect(task); await AgentRuntime.manager().cancelQueued(sessionId, requestId);
  }
  async dismissQueued(sessionId: string, requestId: string, sourceId: string = ''): Promise<void> {
    const task = this.task(sessionId); this.input(task, sourceId); this.host(task);
    const checked = this.context.beforeInput(sessionId); if (checked) await checked;
    await this.connect(task); await AgentRuntime.manager().dismissQueued(sessionId, requestId);
  }
  /** Promote a queued follow-up into a steering message without leaving a duplicate queue entry. */
  async steerQueued(sessionId: string, requestId: string, sourceId: string = ''): Promise<void> {
    const identity = AppIdentityRuntime.access();
    const task = this.task(sessionId); this.input(task, sourceId); this.host(task);
    const checked = this.context.beforeInput(sessionId); if (checked) await checked;
    await this.connect(task);
    identity();
    await AgentRuntime.manager().steerQueued(sessionId, requestId);
  }
  async compact(sessionId: string, sourceId: string = ''): Promise<void> {
    const task = this.task(sessionId); this.input(task, sourceId); this.host(task);
    const checked = this.context.beforeInput(sessionId); if (checked) await checked;
    await this.connect(task);
    await AgentRuntime.manager().compact(sessionId);
  }
  async continueSession(sessionId: string, sourceId: string = '', completionGuard?: () => boolean): Promise<void> {
    return this.recover(sessionId, 'continue', sourceId, completionGuard);
  }
  async retry(sessionId: string, sourceId: string = '', completionGuard?: () => boolean): Promise<void> {
    return this.recover(sessionId, 'retry', sourceId, completionGuard);
  }
  private async recover(sessionId: string, mode: 'continue' | 'retry', sourceId: string, completionGuard?: () => boolean): Promise<void> {
    const task = this.task(sessionId); this.input(task, sourceId);
    await this.send(task, async (): Promise<void> => {
      await this.connect(task);
      const view = this.view(task);
      if (view.busy || view.pendingOperation || view.snapshot?.activeRunId || view.snapshot?.history?.after || !view.capabilities.includes('runs.recover'))
        throw new Error(localized($r('app.string.application_load_the_latest_history_and_finish_the_task_before_retrying_the_m')));
      if (isGlobalTask(task)) await LocalAgentRuntime.manager().continueTask(task, mode);
      else await AgentRuntime.manager().continueTask(task, this.host(task), mode);
    }, completionGuard);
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
        if (!this.view(task).snapshot) throw new Error(localized($r('app.string.application_read_the_latest_history_before_paginating_loaded_records')));
      } else await this.loadHistory(task.id, direction as SessionHistoryDirection, args.entryId);
      const view = this.view(task);
      const messages = view.snapshot?.messages ?? [];
      const offset = args.offset ?? 0;
      const limit = args.limit ?? 30;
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
      if (args.expectedRevision !== undefined && args.expectedRevision !== value.revision) throw new Error(localized($r('app.string.application_chat_history_changed_read_the_navigation_again')));
      const offset = args.offset ?? 0;
      const limit = args.limit ?? 100;
      return JSON.stringify({ sessionId: task.id, revision: value.revision, total: value.total,
        anchors: value.anchors.slice(offset, offset + limit), nextOffset: offset + limit < value.anchors.length ? offset + limit : undefined });
    }
    if (name === 'read_session_detail') return JSON.stringify(await this.detail(task.id, args.detailRef!, args.field ?? 'output', args.offset ?? 0));
    if (name === 'submit_session_message') {
      if (!args.prompt?.trim()) throw new Error(localized($r('app.string.application_enter_task_content')));
      const request = copyTaskSession(task); request.draft = args.prompt!; request.attachments = [];
      await this.submit(request, sourceId, true);
    } else if (name === 'enqueue_session_message') {
      const request = copyTaskSession(task); request.draft = args.prompt!; request.attachments = [];
      await this.enqueue(request, (args.queueMode ?? 'followUp') as AgentQueueMode, sourceId);
    } else if (name === 'cancel_session_queued_message') await this.cancelQueued(task.id, args.requestId!, sourceId);
    else if (name === 'compact_session') await this.compact(task.id, sourceId);
    else if (name === 'continue_session') await this.continueSession(task.id, sourceId);
    else if (name === 'retry_session') await this.retry(task.id, sourceId);
    else throw new Error(localized($r('app.string.application_unknown_chat_operation')));
    return JSON.stringify({ sessionId: task.id, applied: true, status: this.view(task).snapshot?.status ?? task.status });
  }
}
