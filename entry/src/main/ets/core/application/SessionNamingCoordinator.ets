import { localized } from '../../shared/i18n/Localization';
import { ApplicationWorkbench } from './ApplicationWorkbench';
import { ApplicationSessions } from './ApplicationSessions';
import { SessionNamingPreferences } from './SessionNamingPreferences';
import { AgentRuntime, AgentView } from '../agent/AgentRuntime';
import { LocalAgentRuntime } from '../agent/local/LocalAgentRuntime';
import { TaskSession, PersistedWorkbench, isGlobalTask } from '../workspace/WorkbenchModels';
import { copyTaskSession } from '../workspace/WorkbenchManagement';
import { sessionDeletionPending } from '../workspace/SessionDeletion';

/** Names are an application capability, independent of any mounted chat/settings page. */
export class SessionNamingCoordinator {
  private state: ApplicationWorkbench;
  private views: Map<string, AgentView> = new Map<string, AgentView>();
  private timers: Map<string, number> = new Map<string, number>();
  private active: Set<string> = new Set<string>();
  private manualRequests: Set<string> = new Set<string>();
  private syncing: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private attempted: Map<string, string> = new Map<string, string>();
  private disposed: boolean = false;
  private stopState: () => void;
  private stopConfig: () => void;
  private stopPersistence: () => void;
  private listener: (view: AgentView) => void = (view: AgentView): void => this.observe(view);
  constructor(state: ApplicationWorkbench) {
    this.state = state;
    this.stopPersistence = state.subscribePersistence(() => this.views.forEach((view: AgentView) => this.observe(view)));
    this.stopState = state.subscribe(() => this.views.forEach((view: AgentView) => this.observe(view)));
    this.stopConfig = SessionNamingPreferences.subscribe(() => this.views.forEach((view: AgentView) => this.observe(view)));
    AgentRuntime.manager().subscribe(this.listener); LocalAgentRuntime.manager().subscribe(this.listener);
  }
  dispose(): void {
    this.disposed = true; this.stopState(); this.stopConfig(); this.stopPersistence();
    this.active.forEach((id: string) => this.cancel(id));
    this.timers.forEach((timer: number) => clearTimeout(timer)); this.timers.clear();
    AgentRuntime.manager().unsubscribe(this.listener); LocalAgentRuntime.manager().unsubscribe(this.listener);
  }
  private cancel(id: string): void {
    LocalAgentRuntime.manager().cancelTitle(id); AgentRuntime.manager().cancelTitle(id);
  }
  private observe(view: AgentView): void {
    this.views.set(view.taskId, view);
    if (this.disposed || this.timers.has(view.taskId)) return;
    this.timers.set(view.taskId, setTimeout(() => { this.timers.delete(view.taskId); this.consider(view.taskId); }, 0));
  }
  private available(task: TaskSession | undefined, view: AgentView | undefined): boolean {
    if (!task || !view?.snapshot || !view.connected || view.busy || view.snapshot.activeRunId ||
      task.archived || sessionDeletionPending(task.id, task)) return false;
    const parent = this.state.snapshot().projects.find((p) => p.id === task.projectId);
    return isGlobalTask(task) || !!parent && view.capabilities.includes('session.title');
  }
  private automaticTurnKey(view: AgentView): string {
    const snapshot = view.snapshot;
    if (!snapshot || snapshot.lastError || snapshot.status === 'failed' || snapshot.status === 'interrupted') return '';
    const messages = snapshot.messages;
    const assistant = messages.slice().reverse().find((m) => m.role === 'assistant');
    const user = messages.slice().reverse().find((m) => m.role === 'user');
    return assistant && user && assistant.runId === user.runId && messages.indexOf(assistant) > messages.indexOf(user) &&
      assistant.status === 'completed' && !!assistant.text.trim() ? user.id + ':' + assistant.id : '';
  }
  /** A manual title can use earlier history, even if the newest request never got a reply. */
  private manualContextKey(view: AgentView, local: boolean): string {
    const snapshot = view.snapshot;
    if (!snapshot) return '';
    const messages = snapshot.messages;
    // The SSH title service also reads the first user entry outside the displayed history page.
    const pagedRemote = !local && (snapshot.history?.before || snapshot.history?.after);
    if (!pagedRemote && !messages.some((m) => m.role === 'user' && (!m.status || m.status === 'completed') && !!m.text.trim())) return '';
    const tail = messages[messages.length - 1];
    return JSON.stringify([snapshot.latestSeq, snapshot.history?.revision, tail?.runId, tail?.id, tail?.status]);
  }
  private consider(id: string): void {
    if (!this.state.isReady() || this.disposed) return;
    const task = this.state.snapshot().tasks.find((t: TaskSession) => t.id === id); const view = this.views.get(id);
    if (this.active.has(id) && (!SessionNamingPreferences.view().enabled && !this.manualRequests.has(id) || !this.available(task, view))) this.cancel(id);
    if (!task) { this.views.delete(id); this.attempted.delete(id); return; }
    // A title sync cancels generation in both runtimes. Keep reconnect events from
    // starting a sync or a second model request while a manual request owns this chat.
    if (this.manualRequests.has(id) || !view?.snapshot || sessionDeletionPending(id, task)) return;
    const durable = this.state.durableSnapshot().tasks.find((t: TaskSession) => t.id === id);
    // Sync only committed names: a failed save must not rename remote history.
    const saved = durable?.title === task.title && (durable?.titleRevision ?? 0) === (task.titleRevision ?? 0);
    // This also propagates manual edits made through Agent tools and catches up after reconnecting.
    if (saved && view.connected && !view.busy && (isGlobalTask(task) || view.capabilities.includes('session.title')) && !this.syncing.has(id) &&
      (view.snapshot.title !== task.title || (view.snapshot.titleRevision ?? 0) !== (task.titleRevision ?? 0))) {
      const operation = isGlobalTask(task) ? LocalAgentRuntime.manager().syncTitle(task) : AgentRuntime.manager().syncTitle(task);
      this.syncing.set(id, operation);
      operation.then(() => {
        this.syncing.delete(id); const latest = this.views.get(id);
        if (latest?.snapshot?.title === task.title && (latest.snapshot.titleRevision ?? 0) === (task.titleRevision ?? 0)) this.observe(latest);
      },
        () => { this.syncing.delete(id); });
      return;
    }
    if (!saved || this.syncing.has(id) || !SessionNamingPreferences.view().enabled || this.active.has(id) || !this.available(task, view) ||
      !['placeholder', 'fallback'].includes(task.titleSource ?? '')) return;
    // A freshly forked snapshot can already contain a completed turn from the parent.
    if (task.forkOrigin && (!task.forkOrigin.contextReady || !durable?.lastSentOrder)) return;
    const key = this.automaticTurnKey(view); if (!key || this.attempted.get(id) === key) return;
    this.generate(id, false).catch(() => {});
  }
  /** Only explicit UI actions supply a connector. Agent tools retain their connected-session scope. */
  async regenerate(id: string, sessions?: ApplicationSessions): Promise<string> {
    if (this.disposed || !this.state.isReady()) throw new Error(localized($r('app.string.application_workbench_is_not_ready')));
    if (this.active.has(id) || this.manualRequests.has(id))
      throw new Error(localized($r('app.string.application_title_generation_is_in_progress_try_again_later')));
    const before = this.state.snapshot().tasks.find((task: TaskSession) => task.id === id);
    if (!before) throw new Error(localized($r('app.string.application_chat_does_not_exist_list_chats_first')));
    this.manualRequests.add(id);
    try {
      if (sessions) {
        const ready = await sessions.prepareTitle(id);
        if (this.disposed || ready.taskId !== id) throw new Error(localized($r('app.string.agent_connection_canceled_152')));
        this.views.set(id, ready);
      }
      const sync = this.syncing.get(id);
      if (sync) await sync;
      const current = this.state.snapshot().tasks.find((task: TaskSession) => task.id === id);
      if (this.disposed || !current || current.archived || sessionDeletionPending(id, current) ||
        current.hostId !== before.hostId || current.projectId !== before.projectId || current.directory !== before.directory ||
        current.title !== before.title || current.titleSource !== before.titleSource || current.titleRevision !== before.titleRevision)
        throw new Error(localized($r('app.string.application_chat_or_title_changed_the_latest_name_was_preserved')));
      return await this.generate(id, true);
    } finally {
      this.manualRequests.delete(id);
      const latest = this.views.get(id);
      if (!this.disposed && latest) this.observe(latest);
    }
  }
  private async generate(id: string, manual: boolean): Promise<string> {
    const initial = this.state.snapshot().tasks.find((task: TaskSession) => task.id === id); const view = this.views.get(id);
    if (view?.busy || view?.snapshot?.activeRunId)
      throw new Error(localized($r('app.string.agent_wait_for_the_current_response_before_generating_a_title_137')));
    if (view?.connected && initial && !isGlobalTask(initial) && !view.capabilities.includes('session.title'))
      throw new Error(localized($r('app.string.application_remote_title_unsupported')));
    if (!initial || !this.available(initial, view))
      throw new Error(view?.connectionError || localized($r('app.string.application_connect_to_the_chat_and_wait_for_the_reply_to_finish')));
    if (this.active.has(id)) throw new Error(localized($r('app.string.application_title_generation_is_in_progress_try_again_later')));
    const revision = initial.titleRevision ?? 0;
    const turn = this.automaticTurnKey(view!);
    const config = SessionNamingPreferences.view();
    const contextKey = manual ? this.manualContextKey(view!, isGlobalTask(initial)) : turn;
    if (!contextKey) throw new Error(localized($r('app.string.application_not_enough_chat_content_to_generate_a_title_yet')));
    this.active.add(id);
    if (turn) this.attempted.set(id, turn);
    try {
      const title = isGlobalTask(initial) ? await LocalAgentRuntime.manager().generateTitle(initial) : await AgentRuntime.manager().generateTitle(initial);
      if (!title || !title.trim() || title.length > 80 || /[\r\n\u0000-\u001f]/.test(title)) throw new Error(localized($r('app.string.application_no_suitable_title_was_generated_the_original_name_was_preserved')));
      const base = this.state.snapshot(); const current = base.tasks.find((task: TaskSession) => task.id === id); const latest = this.views.get(id);
      if (this.disposed || !current || !this.available(current, latest) || (current.titleRevision ?? 0) !== revision ||
        current.title !== initial.title || current.titleSource !== initial.titleSource ||
        (manual ? this.manualContextKey(latest!, isGlobalTask(current)) : this.automaticTurnKey(latest!)) !== contextKey ||
        (!manual && (!SessionNamingPreferences.view().enabled || SessionNamingPreferences.view().revision !== config.revision)))
        throw new Error(localized($r('app.string.application_chat_or_title_changed_the_latest_name_was_preserved')));
      const next = copyTaskSession(current); next.title = title; next.titleSource = manual ? 'manual' : 'auto'; next.titleRevision = revision + 1;
      const changed: PersistedWorkbench = { version: base.version, hosts: base.hosts, projects: base.projects,
        tasks: base.tasks.map((task: TaskSession) => task.id === id ? next : task), workspaces: base.workspaces,
        selectedTaskId: base.selectedTaskId, setupDraft: base.setupDraft, projectNavigation: base.projectNavigation };
      await this.state.commit(base, changed);
      return title;
    } finally { this.active.delete(id); }
  }
}
