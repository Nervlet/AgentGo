import { localized } from '../../shared/i18n/Localization';
import { ApplicationWorkbench } from './ApplicationWorkbench';
import { SessionNamingPreferences } from './SessionNamingPreferences';
import { AgentRuntime, AgentView } from '../agent/AgentRuntime';
import { LocalAgentRuntime } from '../agent/local/LocalAgentRuntime';
import { TaskSession, PersistedWorkbench, isGlobalTask } from '../workspace/WorkbenchModels';
import { copyTaskSession } from '../workspace/WorkbenchManagement';
import { sessionDeletionPending } from '../workspace/SessionDeletion';

/** Names are an application capability, independent of any mounted chat/settings page. */
export class SessionNamingCoordinator {
  private requireMembership: () => void;
  private state: ApplicationWorkbench;
  private views: Map<string, AgentView> = new Map<string, AgentView>();
  private timers: Map<string, number> = new Map<string, number>();
  private active: Set<string> = new Set<string>();
  private manualRequests: Set<string> = new Set<string>();
  private syncing: Set<string> = new Set<string>();
  private attempted: Map<string, string> = new Map<string, string>();
  private disposed: boolean = false;
  private stopState: () => void;
  private stopConfig: () => void;
  private stopPersistence: () => void;
  private listener: (view: AgentView) => void = (view: AgentView): void => this.observe(view);
  constructor(state: ApplicationWorkbench, requireMembership: () => void = (): void => {}) {
    this.requireMembership = requireMembership;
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
    if (!task || !view?.snapshot || !view.connected || view.busy || view.snapshot.activeRunId || task.archived || sessionDeletionPending(task.id)) return false;
    const parent = this.state.snapshot().projects.find((p) => p.id === task.projectId);
    return isGlobalTask(task) || !!parent && view.capabilities.includes('session.title');
  }
  private turnKey(view: AgentView): string {
    const messages = view.snapshot?.messages ?? [];
    const assistant = messages.slice().reverse().find((m) => m.role === 'assistant');
    const user = messages.slice().reverse().find((m) => m.role === 'user');
    return assistant && user && assistant.runId === user.runId && messages.indexOf(assistant) > messages.indexOf(user) &&
      assistant.status === 'completed' && !!assistant.text.trim() && !view.snapshot?.lastError ? user.id + ':' + assistant.id : '';
  }
  private consider(id: string): void {
    if (!this.state.isReady() || this.disposed) return;
    const task = this.state.snapshot().tasks.find((t: TaskSession) => t.id === id); const view = this.views.get(id);
    if (this.active.has(id) && (!SessionNamingPreferences.view().enabled && !this.manualRequests.has(id) || !this.available(task, view))) this.cancel(id);
    if (!task) { this.views.delete(id); this.attempted.delete(id); return; }
    if (!view?.snapshot || sessionDeletionPending(id)) return;
    const durable = this.state.durableSnapshot().tasks.find((t: TaskSession) => t.id === id);
    // Sync only committed names: a failed save must not rename remote history.
    const saved = durable?.title === task.title && (durable?.titleRevision ?? 0) === (task.titleRevision ?? 0);
    // This also propagates manual edits made through Agent tools and catches up after reconnecting.
    if (saved && view.connected && !view.busy && (isGlobalTask(task) || view.capabilities.includes('session.title')) && !this.syncing.has(id) &&
      (view.snapshot.title !== task.title || (view.snapshot.titleRevision ?? 0) !== (task.titleRevision ?? 0))) {
      this.syncing.add(id);
      const operation = isGlobalTask(task) ? LocalAgentRuntime.manager().syncTitle(task) : AgentRuntime.manager().syncTitle(task);
      operation.then(() => {
        this.syncing.delete(id); const latest = this.views.get(id);
        if (latest?.snapshot?.title === task.title && (latest.snapshot.titleRevision ?? 0) === (task.titleRevision ?? 0)) this.observe(latest);
      },
        () => { this.syncing.delete(id); });
      return;
    }
    if (!saved || this.syncing.has(id) || !SessionNamingPreferences.view().enabled || this.active.has(id) || !this.available(task, view) ||
      !['placeholder', 'fallback'].includes(task.titleSource ?? '')) return;
    const key = this.turnKey(view); if (!key || this.attempted.get(id) === key) return;
    this.attempted.set(id, key);
    this.generate(id, false).catch(() => {});
  }
  async regenerate(id: string): Promise<string> { this.requireMembership(); return this.generate(id, true); }
  private async generate(id: string, manual: boolean): Promise<string> {
    const initial = this.state.snapshot().tasks.find((task: TaskSession) => task.id === id); const view = this.views.get(id);
    if (!initial || !this.available(initial, view)) throw new Error(localized($r('app.string.application_connect_to_the_chat_and_wait_for_the_reply_to_finish')));
    if (this.active.has(id)) throw new Error(localized($r('app.string.application_title_generation_is_in_progress_try_again_later')));
    const revision = initial.titleRevision ?? 0; const turn = this.turnKey(view!); const config = SessionNamingPreferences.view();
    if (!turn) throw new Error(localized($r('app.string.application_not_enough_chat_content_to_generate_a_title_yet')));
    this.active.add(id); if (manual) this.manualRequests.add(id);
    try {
      const title = isGlobalTask(initial) ? await LocalAgentRuntime.manager().generateTitle(initial) : await AgentRuntime.manager().generateTitle(initial);
      if (!title || !title.trim() || title.length > 80 || /[\r\n\u0000-\u001f]/.test(title)) throw new Error(localized($r('app.string.application_no_suitable_title_was_generated_the_original_name_was_preserved')));
      const base = this.state.snapshot(); const current = base.tasks.find((task: TaskSession) => task.id === id); const latest = this.views.get(id);
      if (this.disposed || !current || !this.available(current, latest) || (current.titleRevision ?? 0) !== revision ||
        current.title !== initial.title || current.titleSource !== initial.titleSource || this.turnKey(latest!) !== turn ||
        (!manual && (!SessionNamingPreferences.view().enabled || SessionNamingPreferences.view().revision !== config.revision)))
        throw new Error(localized($r('app.string.application_chat_or_title_changed_the_latest_name_was_preserved')));
      const next = copyTaskSession(current); next.title = title; next.titleSource = manual ? 'manual' : 'auto'; next.titleRevision = revision + 1;
      const changed: PersistedWorkbench = { version: base.version, hosts: base.hosts, projects: base.projects,
        tasks: base.tasks.map((task: TaskSession) => task.id === id ? next : task), workspaces: base.workspaces,
        selectedTaskId: base.selectedTaskId, setupDraft: base.setupDraft, projectNavigation: base.projectNavigation };
      await this.state.commit(base, changed);
      return title;
    } finally { this.active.delete(id); this.manualRequests.delete(id); }
  }
}
