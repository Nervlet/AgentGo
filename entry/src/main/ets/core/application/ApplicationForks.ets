import { localized } from '../../shared/i18n/Localization';
import { util } from '@kit.ArkTS';
import { AgentRuntime } from '../agent/AgentRuntime';
import { AgentImageInput } from '../agent/AgentProtocol';
import { LocalAgentRuntime } from '../agent/local/LocalAgentRuntime';
import { HostProfile } from '../ssh/HostProfile';
import { PersistedWorkbench, TaskSession, ChatMessage, ProjectProfile, ProjectLocation, isGlobalTask, newProjectTask } from '../workspace/WorkbenchModels';
import { copyTaskSession } from '../workspace/WorkbenchManagement';
import { TaskAttachment, copyAttachment, attachmentDraftFromPrompt, attachmentsFromHistoryImages } from '../workspace/TaskAttachment';
import { sessionDeletionPending } from '../workspace/SessionDeletion';

export interface ApplicationForkArgs { sessionId?: string; messageId?: string; editing?: boolean; }
export interface ApplicationForkContext {
  snapshot: () => PersistedWorkbench;
  commit: (base: PersistedWorkbench, next: PersistedWorkbench) => Promise<void>;
  ready: () => boolean;
  beforeInput: (sessionId: string) => void | Promise<void>;
  removeAttachment: (id: string) => Promise<void>;
  /** Composition supplies native navigation and shared successful-send ordering. */
  selectSession?: (sessionId: string) => void;
  send: (task: TaskSession, operation: () => Promise<void>) => Promise<void>;
}

/** History forks and in-place edit previews shared by native chat and CodeMode. */
export class ApplicationForks {
  private context: ApplicationForkContext;
  private active: Set<string> = new Set();
  private forking: Set<string> = new Set();
  constructor(context: ApplicationForkContext) { this.context = context; }
  busy(sessionId: string): boolean { return this.active.has(sessionId); }
  private task(sessionId: string | undefined): TaskSession {
    if (!this.context.ready()) throw new Error(localized($r('app.string.application_workbench_is_not_ready')));
    const task = this.context.snapshot().tasks.find((item: TaskSession) => item.id === sessionId);
    if (!task || task.archived) throw new Error(localized($r('app.string.application_chat_does_not_exist_or_is_archived')));
    if (sessionDeletionPending(task.id, task)) throw new Error(localized($r('app.string.application_chat_deletion_is_incomplete_continue_cleanup')));
    return task;
  }
  private host(task: TaskSession): HostProfile {
    const host = this.context.snapshot().hosts.find((item: HostProfile) => item.id === task.hostId && !item.removed);
    if (!host) throw new Error(localized($r('app.string.application_chat_connection_no_longer_exists')));
    return host;
  }
  private input(task: TaskSession, sourceId: string = ''): void | Promise<void> {
    if (sourceId === task.id) throw new Error(localized($r('app.string.application_the_assistant_cannot_modify_its_own_running_chat')));
    if (this.busy(task.id)) throw new Error(localized($r('app.string.application_fork_operation_is_in_progress_try_again_later')));
    return this.context.beforeInput(task.id);
  }
  restoreSource(source: TaskSession): TaskSession {
    const restored = copyTaskSession(source);
    const preview = source.forkDraft;
    if (!preview) return restored;
    restored.draft = preview.originalDraft;
    restored.attachments = preview.originalAttachments?.map((file: TaskAttachment) => copyAttachment(file, true));
    restored.forkDraft = undefined;
    return restored;
  }
  private imageAttachments(images: AgentImageInput[] | undefined, source: TaskSession): TaskAttachment[] {
    if (!images?.length) return [];
    return attachmentsFromHistoryImages(images, this.host(source), source.directory, (): string => util.generateRandomUUID());
  }
  async preview(sessionId: string, messageId: string, editing: boolean = false, sourceId: string = ''): Promise<string> {
    const source = this.task(sessionId);
    const checked = this.input(source, sourceId); if (checked) await checked;
    const view = isGlobalTask(source) ? LocalAgentRuntime.manager().view(source.id) : AgentRuntime.manager().view(source.id);
    let message = source.messages.find((item: ChatMessage) => (item.id === messageId || item.id === 'agent-' + messageId) && item.role === 'user');
    // Tool history can be loaded while another conversation is visible. Its authoritative runtime
    // page is usable without requiring the UI to project that page into the workbench first.
    if (!message) {
      const loaded = view.snapshot?.messages.find((item) => item.role === 'user' && (item.id === messageId || 'agent-' + item.id === messageId));
      if (loaded) message = { id: 'agent-' + loaded.id, role: 'user', text: loaded.text, time: loaded.createdAt,
        piEntryId: loaded.piEntryId, images: loaded.images, runId: loaded.runId };
    }
    if (!message?.piEntryId || source.forkDraft || this.busy(source.id) || (source.forkOrigin && !source.forkOrigin.contextReady))
      throw new Error(localized($r('app.string.application_this_message_cannot_be_forked_or_edited_right_now')));
    if (!editing) {
      if (isGlobalTask(source)) throw new Error(localized($r('app.string.application_global_phone_chats_do_not_support_forking_yet')));
      if (source.workspace || !view.connected || !view.capabilities.includes('session.fork'))
        throw new Error(localized($r('app.string.application_this_message_cannot_be_forked_or_edited_right_now')));
      return this.createFork(source, message);
    }
    const latest = view.snapshot?.messages.filter((item) => item.role === 'user').pop();
    const latestMatches = latest ? latest.piEntryId === message.piEntryId : source.messages.filter((item: ChatMessage) => item.role === 'user').pop()?.id === message.id;
    if (!latestMatches || view.snapshot?.history?.after || view.pendingOperation || !this.canEdit(source))
      throw new Error(localized($r('app.string.application_load_the_latest_history_and_finish_the_task_before_editing_the_la')));
    const preview = copyTaskSession(source);
    preview.forkDraft = { editing: true, entryId: message.piEntryId,
      messageId: message.id, sourceLabel: source.title, originalDraft: source.draft,
      originalAttachments: source.attachments?.map((file: TaskAttachment) => copyAttachment(file)) };
    preview.draft = attachmentDraftFromPrompt(message.text, message.images); preview.attachments = this.imageAttachments(message.images, source);
    const base = this.context.snapshot();
    const next = this.context.snapshot();
    next.tasks = next.tasks.map((item: TaskSession) => item.id === source.id ? preview : item);
    this.active.add(source.id);
    try { await this.context.commit(base, next); }
    finally { this.active.delete(source.id); }
    return source.id;
  }
  private canEdit(task: TaskSession): boolean {
    const view = isGlobalTask(task) ? LocalAgentRuntime.manager().view(task.id) : AgentRuntime.manager().view(task.id);
    return task.status !== 'running' && !view.snapshot?.activeRunId && !view.busy && view.capabilities.includes('session.edit');
  }
  async cancelPreview(sessionId: string, sourceId: string = ''): Promise<boolean> {
    const source = this.task(sessionId);
    const checked = this.input(source, sourceId); if (checked) await checked;
    if (this.busy(source.id)) throw new Error(localized($r('app.string.application_fork_operation_is_in_progress_try_again_later')));
    if (!source.forkDraft) return false;
    const targetId = source.forkDraft.targetTaskId;
    const target = targetId ? this.context.snapshot().tasks.find((item: TaskSession) => item.id === targetId) : undefined;
    const keepTarget = !!target && AgentRuntime.manager().isEnabled(target.id);
    const restored = this.restoreSource(source);
    const base = this.context.snapshot();
    const next = this.context.snapshot();
    next.tasks = next.tasks.filter((item: TaskSession) => keepTarget || item.id !== targetId).map((item: TaskSession) => {
      if (item.id === source.id) return restored;
      if (keepTarget && item.id === targetId) { const pending = copyTaskSession(item); pending.status = 'waiting'; return pending; }
      return item;
    });
    await this.context.commit(base, next);
    for (const file of source.attachments ?? []) {
      if (!this.context.snapshot().tasks.some((task: TaskSession) =>
        (task.attachments ?? []).concat(task.forkDraft?.originalAttachments ?? []).some((item: TaskAttachment) => item.id === file.id)))
        await this.context.removeAttachment(file.id);
    }
    return keepTarget;
  }
  async sendEdited(sessionId: string): Promise<void> {
    const task = this.task(sessionId);
    const checked = this.input(task); if (checked) await checked;
    const entryId = task.forkDraft?.entryId;
    if (!entryId || !task.forkDraft?.editing || this.busy(task.id))
      throw new Error(localized($r('app.string.application_edit_draft_changed_reopen_it_and_retry')));
    if (!this.canEdit(task))
      throw new Error(localized($r('app.string.application_load_the_latest_history_and_finish_the_task_before_editing_the_la')));
    this.active.add(task.id);
    try {
      await this.context.send(task, async (): Promise<void> => {
        if (isGlobalTask(task)) await LocalAgentRuntime.manager().send(task, false, entryId);
        else await AgentRuntime.manager().send(task, this.host(task), false, undefined, undefined, entryId);
      });
    } finally { this.active.delete(task.id); }
  }
  private async markContextReady(sessionId: string, expectedDraft: string, draft?: string): Promise<void> {
    const task = this.task(sessionId); if (!task.forkOrigin) return;
    const updateDraft = draft !== undefined && draft !== task.draft && task.draft === expectedDraft;
    if (task.forkOrigin.contextReady && !updateDraft) return;
    const ready = copyTaskSession(task); ready.forkOrigin!.contextReady = true;
    if (updateDraft) ready.draft = draft!;
    const base = this.context.snapshot();
    const next = this.context.snapshot();
    next.tasks = next.tasks.map((item: TaskSession) => item.id === task.id ? ready : item);
    await this.context.commit(base, next);
  }
  async prepareTarget(sessionId: string, images?: AgentImageInput[]): Promise<void> {
    const target = this.task(sessionId);
    const origin = target.forkOrigin;
    if (!origin || origin.contextReady) return;
    const manager = AgentRuntime.manager();
    const host = this.host(target);
    let draft: string | undefined;
    if (!manager.isEnabled(target.id)) {
      const source = this.task(origin.sourceTaskId);
      if (!manager.view(source.id).connected) await manager.connect(source, host);
      const prompt = await manager.fork(source, host, origin.messageId, target);
      // On the initial fork prefer Pi's full text over a clipped history row.
      if (images !== undefined) draft = attachmentDraftFromPrompt(prompt, images);
    } else await manager.connect(target, host);
    await this.markContextReady(target.id, target.draft, draft);
  }
  private async createFork(source: TaskSession, message: ChatMessage): Promise<string> {
    if (this.forking.has(source.id)) throw new Error(localized($r('app.string.application_fork_operation_is_in_progress_try_again_later')));
    const state = this.context.snapshot();
    const host = this.host(source);
    const project = state.projects.find((item: ProjectProfile) => item.id === source.projectId);
    const location = project?.locations.find((item: ProjectLocation) => item.id === source.locationId && !item.retired);
    if (!project || !location || location.hostId !== source.hostId || location.directory !== source.directory)
      throw new Error(localized($r('app.string.application_project_execution_location_changed_reopen_it_and_retry')));
    const title = localized($r('app.string.application_fork_title'), source.title).slice(0, 80);
    const target = newProjectTask(project, location, host, title);
    // The inherited label is provisional until the branch gets a reply of its own.
    target.titleSource = 'fallback';
    target.draft = attachmentDraftFromPrompt(message.text, message.images);
    target.attachments = this.imageAttachments(message.images, source);
    target.forkOrigin = { sourceTaskId: source.id, messageId: 'pi-' + message.piEntryId!, contextReady: false };
    this.forking.add(source.id); this.active.add(target.id);
    try {
      // Persist the target ID and composer before any RPC. Do not stage any
      // changes to the source: its input and stream can keep updating.
      const next = this.context.snapshot();
      next.tasks = [target].concat(next.tasks);
      await this.context.commit(state, next);
      await this.prepareTarget(target.id, message.images ?? []);
      AgentRuntime.manager().acknowledgeForkDraft(target.id);
      return target.id;
    } catch (error) {
      // Without a pending routing record there was no remote fork to reconcile.
      if (!AgentRuntime.manager().isEnabled(target.id)) {
        const base = this.context.snapshot();
        const next = this.context.snapshot();
        next.tasks = next.tasks.filter((item: TaskSession) => item.id !== target.id);
        if (base.tasks.length !== next.tasks.length) {
          try { await this.context.commit(base, next); } catch (_) {}
        }
      }
      throw error as Error;
    } finally { this.forking.delete(source.id); this.active.delete(target.id); }
  }
  async execute(name: string, args: ApplicationForkArgs, sourceId: string = ''): Promise<string> {
    if (name === 'prepare_session_fork') {
      const sessionId = await this.preview(args.sessionId!, args.messageId!, args.editing ?? false, sourceId);
      this.context.selectSession?.(sessionId);
      return JSON.stringify({ sessionId, sourceSessionId: args.sessionId, prepared: true, requiresInteraction: true, sent: false,
        message: args.editing ? localized($r('app.string.application_edit_draft_saved')) : localized($r('app.string.application_fork_created_review_draft')) });
    }
    if (name !== 'cancel_session_fork') throw new Error(localized($r('app.string.application_unknown_fork_operation')));
    const retainedTarget = await this.cancelPreview(args.sessionId!, sourceId);
    return JSON.stringify({ sessionId: args.sessionId, cancelled: true, retainedTarget });
  }
}
