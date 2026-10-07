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

/** Durable preview and fork routing shared by the native composer and CodeMode. */
export class ApplicationForks {
  private context: ApplicationForkContext;
  private active: Set<string> = new Set();
  constructor(context: ApplicationForkContext) { this.context = context; }
  busy(sessionId: string): boolean { return this.active.has(sessionId); }
  private task(sessionId: string | undefined): TaskSession {
    if (!this.context.ready()) throw new Error('工作台尚未就绪');
    const task = this.context.snapshot().tasks.find((item: TaskSession) => item.id === sessionId);
    if (!task || task.archived) throw new Error('会话不存在或已归档');
    if (sessionDeletionPending(task.id, task)) throw new Error('此会话删除未完成，请继续清理');
    return task;
  }
  private host(task: TaskSession): HostProfile {
    const host = this.context.snapshot().hosts.find((item: HostProfile) => item.id === task.hostId && !item.removed);
    if (!host) throw new Error('会话连接已不存在');
    return host;
  }
  private input(task: TaskSession, sourceId: string = ''): void | Promise<void> {
    if (sourceId === task.id) throw new Error('当前助手不能修改自身正在执行的会话');
    if (this.busy(task.id)) throw new Error('分支正在处理，请稍后重试');
    return this.context.beforeInput(task.id);
  }
  restoreSource(source: TaskSession): TaskSession {
    const restored = copyTaskSession(source), preview = source.forkDraft;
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
  async preview(sessionId: string, messageId: string, editing: boolean = false, sourceId: string = ''): Promise<void> {
    const source = this.task(sessionId), checked = this.input(source, sourceId); if (checked) await checked;
    const view = isGlobalTask(source) ? LocalAgentRuntime.manager().view(source.id) : AgentRuntime.manager().view(source.id);
    let message = source.messages.find((item: ChatMessage) => (item.id === messageId || item.id === 'agent-' + messageId) && item.role === 'user');
    // Tool history can be loaded while another conversation is visible. Its authoritative runtime
    // page is usable without requiring the UI to project that page into the workbench first.
    if (!message) {
      const loaded = view.snapshot?.messages.find((item) => item.role === 'user' && (item.id === messageId || 'agent-' + item.id === messageId));
      if (loaded) message = { id: 'agent-' + loaded.id, role: 'user', text: loaded.text, time: loaded.createdAt,
        piEntryId: loaded.piEntryId, images: loaded.images, runId: loaded.runId };
    }
    if (!message || source.forkDraft || source.status === 'running' || this.busy(source.id)) throw new Error('当前消息暂时不能分叉或编辑');
    if (!editing && isGlobalTask(source)) throw new Error('手机全局会话暂不支持分叉');
    const latest = view.snapshot?.messages.filter((item) => item.role === 'user').pop();
    const latestMatches = latest ? latest.piEntryId === message.piEntryId : source.messages.filter((item: ChatMessage) => item.role === 'user').pop()?.id === message.id;
    if (editing && (!message.piEntryId || !latestMatches ||
      view.snapshot?.history?.after || view.busy || view.pendingOperation || !view.capabilities.includes('session.edit')))
      throw new Error('请在最新历史且任务结束后编辑最新用户消息');
    const preview = copyTaskSession(source);
    preview.forkDraft = { editing: editing || undefined, entryId: editing ? message.piEntryId : undefined,
      messageId: message.id, sourceLabel: source.title, originalDraft: source.draft,
      originalAttachments: source.attachments?.map((file: TaskAttachment) => copyAttachment(file)) };
    preview.draft = attachmentDraftFromPrompt(message.text, message.images); preview.attachments = this.imageAttachments(message.images, source);
    const base = this.context.snapshot(), next = this.context.snapshot();
    next.tasks = next.tasks.map((item: TaskSession) => item.id === source.id ? preview : item);
    this.active.add(source.id);
    try { await this.context.commit(base, next); }
    finally { this.active.delete(source.id); }
  }
  async cancelPreview(sessionId: string, sourceId: string = ''): Promise<boolean> {
    const source = this.task(sessionId), checked = this.input(source, sourceId); if (checked) await checked;
    if (this.busy(source.id)) throw new Error('分支正在处理，请稍后重试');
    if (!source.forkDraft) return false;
    const targetId = source.forkDraft.targetTaskId;
    const target = targetId ? this.context.snapshot().tasks.find((item: TaskSession) => item.id === targetId) : undefined;
    const keepTarget = !!target && AgentRuntime.manager().isEnabled(target.id), restored = this.restoreSource(source);
    const base = this.context.snapshot(), next = this.context.snapshot();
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
    const task = this.task(sessionId), checked = this.input(task); if (checked) await checked;
    const entryId = task.forkDraft?.entryId;
    if (!entryId || !task.forkDraft?.editing || this.busy(task.id)) throw new Error('编辑草稿已变化，请重新打开后重试');
    this.active.add(task.id);
    try {
      await this.context.send(task, async (): Promise<void> => {
        if (isGlobalTask(task)) await LocalAgentRuntime.manager().send(task, false, entryId);
        else await AgentRuntime.manager().send(task, this.host(task), false, undefined, undefined, entryId);
      });
    } finally { this.active.delete(task.id); }
  }
  async markContextReady(sessionId: string): Promise<void> {
    const task = this.task(sessionId); if (!task.forkOrigin || task.forkOrigin.contextReady) return;
    const ready = copyTaskSession(task); ready.forkOrigin!.contextReady = true;
    const base = this.context.snapshot(), next = this.context.snapshot();
    next.tasks = next.tasks.map((item: TaskSession) => item.id === task.id ? ready : item);
    await this.context.commit(base, next);
  }
  async prepareTarget(sessionId: string): Promise<void> {
    const target = this.task(sessionId), origin = target.forkOrigin;
    if (!origin || origin.contextReady) return;
    const manager = AgentRuntime.manager(), host = this.host(target);
    if (!manager.isEnabled(target.id)) {
      const source = this.task(origin.sourceTaskId);
      await manager.connect(source, host);
      await manager.fork(source, host, origin.messageId.startsWith('agent-') ? origin.messageId.slice(6) : origin.messageId, target);
    } else await manager.connect(target, host);
    await this.markContextReady(target.id);
  }
  async publishTarget(sourceId: string, targetId: string): Promise<void> {
    const source = this.task(sourceId), target = this.task(targetId);
    if (!source.forkDraft) throw new Error('分支草稿已变化，请重新打开后重试');
    const restored = this.restoreSource(source), branch = copyTaskSession(target);
    if (branch.forkOrigin?.contextReady !== true) branch.status = 'waiting';
    const base = this.context.snapshot(), next = this.context.snapshot();
    next.tasks = [branch].concat(next.tasks.filter((item: TaskSession) => item.id !== targetId).map((item: TaskSession) => item.id === sourceId ? restored : item));
    await this.context.commit(base, next); this.context.selectSession?.(targetId);
    if (branch.forkOrigin?.contextReady === true) AgentRuntime.manager().acknowledgeForkDraft(targetId);
  }
  async sendFork(sessionId: string): Promise<void> {
    const source = this.task(sessionId), checked = this.input(source); if (checked) await checked;
    const preview = source.forkDraft;
    if (!preview || preview.editing || isGlobalTask(source) || this.busy(source.id)) throw new Error('分支草稿已变化，请重新打开后重试');
    const state = this.context.snapshot(), host = this.host(source);
    const project = state.projects.find((item: ProjectProfile) => item.id === source.projectId);
    const location = project?.locations.find((item: ProjectLocation) => item.id === source.locationId && !item.retired);
    if (!project || !location || location.hostId !== source.hostId || location.directory !== source.directory) throw new Error('项目执行地址已变化，请重新打开后重试');
    const existing = preview.targetTaskId ? state.tasks.find((item: TaskSession) => item.id === preview.targetTaskId) : undefined;
    const target = existing ? copyTaskSession(existing) : newProjectTask(project, location, host, (source.title + ' · 分叉').slice(0, 80));
    target.draft = source.draft; target.attachments = source.attachments?.map((file: TaskAttachment) => copyAttachment(file));
    target.forkOrigin = target.forkOrigin ?? { sourceTaskId: source.id, messageId: preview.messageId, contextReady: false };
    let published = false; this.active.add(source.id); this.active.add(target.id);
    try {
      const base = this.context.snapshot(), next = this.context.snapshot();
      next.tasks = [target].concat(next.tasks.filter((item: TaskSession) => item.id !== target.id).map((item: TaskSession) => {
        if (item.id !== source.id || !item.forkDraft) return item;
        const retained = copyTaskSession(item); retained.forkDraft!.targetTaskId = target.id; return retained;
      }));
      // The target identity and source link must be durable before routing any remote RPC.
      await this.context.commit(base, next);
      await this.prepareTarget(target.id); await this.publishTarget(source.id, target.id); published = true;
      await AgentRuntime.manager().connect(target, host);
      const current = this.task(target.id);
      await this.context.send(current, (): Promise<void> => AgentRuntime.manager().send(current, host));
    } catch (error) {
      if (!published && this.context.snapshot().tasks.some((item: TaskSession) => item.id === target.id)) {
        if (AgentRuntime.manager().isEnabled(target.id)) {
          try { await this.publishTarget(source.id, target.id); } catch (_) {}
        } else {
          const base = this.context.snapshot(), next = this.context.snapshot();
          next.tasks = next.tasks.filter((item: TaskSession) => item.id !== target.id).map((item: TaskSession) => {
            if (item.id !== source.id || !item.forkDraft) return item;
            const retained = copyTaskSession(item); retained.forkDraft!.targetTaskId = undefined; return retained;
          });
          try { await this.context.commit(base, next); } catch (_) {}
        }
      }
      throw error as Error;
    } finally { this.active.delete(source.id); this.active.delete(target.id); }
  }
  async execute(name: string, args: ApplicationForkArgs, sourceId: string = ''): Promise<string> {
    if (name === 'prepare_session_fork') {
      await this.preview(args.sessionId!, args.messageId!, args.editing ?? false, sourceId);
      this.context.selectSession?.(args.sessionId!);
      return JSON.stringify({ sessionId: args.sessionId, prepared: true, requiresInteraction: true, sent: false,
        message: '分支或编辑草稿已保存，请在原生会话页核对后点击发送；尚未创建远程分支或执行消息。' });
    }
    if (name !== 'cancel_session_fork') throw new Error('未知分支操作');
    const retainedTarget = await this.cancelPreview(args.sessionId!, sourceId);
    return JSON.stringify({ sessionId: args.sessionId, cancelled: true, retainedTarget });
  }
}
