import { localized } from '../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { formBindingData, formProvider } from '@kit.FormKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AgentRuntime, AgentView, AgentViewListener } from '../core/agent/AgentRuntime';
import { LocalAgentRuntime } from '../core/agent/local/LocalAgentRuntime';
import { ApplicationWorkbench } from '../core/application/ApplicationWorkbench';
import { TaskSurfaceStore } from '../core/application/TaskSurfaceStore';
import { TaskSurfaceSnapshot, TaskSurfaceObservation, buildTaskSurface, emptyTaskSurface, freshTaskSurface,
  taskSurfaceFormData, surfaceRunning, TaskCardSettings, TaskCardList, taskSurfaceSemantic,
  TASK_SURFACE_FRESH_MS, TaskSurfaceFormBinding } from '../core/application/TaskSurfaceModels';

/** Projects live runtime observations, independently of the selected or mounted workbench page. */
export class TaskSurfaceRuntime {
  private static current?: TaskSurfaceRuntime;
  private workbench: ApplicationWorkbench;
  private store: TaskSurfaceStore;
  private observations: TaskSurfaceObservation[] = [];
  private unsubscribe: () => void;
  private listener: AgentViewListener;
  private publishTimer: number = -1;
  private ageTimer: number = -1;
  private formTimer: number = -1;
  private formQueue: Promise<void> = Promise.resolve();
  private pendingForm?: TaskSurfaceSnapshot;
  private lastSavedAt: number = 0;
  private lastFormAt: number = 0;
  private semantic: string = '';
  private foregroundActive: boolean = true;
  private closed: boolean = false;
  private constructor(context: common.UIAbilityContext, workbench: ApplicationWorkbench) {
    this.workbench = workbench; this.store = new TaskSurfaceStore(context.filesDir);
    AppStorage.setOrCreate('taskSurfaceSnapshot', freshTaskSurface(this.store.read()));
    this.unsubscribe = workbench.subscribe(() => this.schedule());
    this.listener = (view: AgentView): void => {
      const next: TaskSurfaceObservation = { taskId: view.taskId, view, observedAt: Date.now() };
      const existing = this.observations.some(item => item.taskId === view.taskId);
      this.observations = existing ? this.observations.map(item => item.taskId === view.taskId ? next : item) : this.observations.concat([next]);
      this.schedule();
    };
    AgentRuntime.manager().subscribe(this.listener); LocalAgentRuntime.manager().subscribe(this.listener);
  }
  static configure(context: common.UIAbilityContext, workbench: ApplicationWorkbench): void {
    if (!TaskSurfaceRuntime.current) TaskSurfaceRuntime.current = new TaskSurfaceRuntime(context, workbench);
  }
  static foreground(active: boolean): void {
    const current = TaskSurfaceRuntime.current; if (!current) return;
    current.foregroundActive = active; current.publish();
  }
  static snapshot(): TaskSurfaceSnapshot {
    return freshTaskSurface(AppStorage.get<TaskSurfaceSnapshot>('taskSurfaceSnapshot') ?? emptyTaskSurface());
  }
  static refresh(): void { TaskSurfaceRuntime.current?.publish(); }
  /** Rebuild presentation from live state; locale changes never reconnect or submit tasks. */
  static languageChanged(): void {
    const current = TaskSurfaceRuntime.current;
    if (!current || current.closed) return;
    current.semantic = ''; current.lastFormAt = 0;
    if (current.formTimer !== -1) clearTimeout(current.formTimer);
    current.formTimer = -1;
    current.publish();
  }

  static cards(): TaskCardSettings[] {
    const current = TaskSurfaceRuntime.current;
    return current ? current.store.forms().map(id => current.store.formSettings(id)).filter(card => !card.temporary) : [];
  }
  static setList(formId: string, list: TaskCardList): void {
    const current = TaskSurfaceRuntime.current;
    if (!current || !current.workbench.isReady()) throw new Error(localized($r('app.string.app_the_workbench_is_not_ready_22')));
    current.store.saveFormList(formId, list);
    current.semantic = ''; current.lastFormAt = 0; current.publish();
  }
  private static refreshing: Set<string> = new Set();
  /** A user click reads existing connections only; it never reconnects or resubmits a pending prompt. */
  static async refreshCard(filesDir: string, formId: string): Promise<void> {
    const store = new TaskSurfaceStore(filesDir);
    if (!store.forms().includes(formId) || TaskSurfaceRuntime.refreshing.has(formId)) return;
    TaskSurfaceRuntime.refreshing.add(formId);
    const card = store.formSettings(formId);
    const update = async (label: string): Promise<void> => {
      if (!store.forms().includes(formId)) return;
      const settings = store.formSettings(formId);
      const data: TaskSurfaceFormBinding = { card: taskSurfaceFormData(store.read(), Date.now(), settings.dimension, settings.list, formId, label) };
      await formProvider.updateForm(formId, formBindingData.createFormBindingData(data));
    };
    try {
      const current = TaskSurfaceRuntime.current;
      if (!current || !current.workbench.isReady()) {
        await update(localized($r('app.string.app_open_the_app_to_sync_23')));
        hilog.info(0x0000, 'AgentGoTaskSurface', 'Manual card refresh needs app synchronization'); return;
      }
      await update(localized($r('app.string.app_refreshing_24')));
      current.publish();
      const value = TaskSurfaceRuntime.snapshot();
      const ids = card.list === 'pinned' ? value.pinnedTaskIds : value.recentTaskIds;
      let synchronized = 0;
      await Promise.all(ids.map(async (id: string): Promise<void> => {
        const task = current.workbench.snapshot().tasks.find(item => item.id === id && !item.archived);
        if (!task) return;
        if (task.scope !== 'global' && !await AgentRuntime.manager().refreshStatus(id)) return;
        const view = task.scope === 'global' ? LocalAgentRuntime.manager().view(id) : AgentRuntime.manager().view(id);
        if (!view.snapshot) return;
        current.listener(view); synchronized += 1;
      }));
      if (current.closed) { await update(localized($r('app.string.app_open_the_app_to_sync_23'))); return; }
      current.semantic = ''; current.publish();
      await current.formQueue;
      await update(synchronized === ids.length ? localized($r('app.string.app_updated_25')) : localized($r('app.string.app_some_statuses_need_syncing_26')));
      hilog.info(0x0000, 'AgentGoTaskSurface', 'Manual card refresh synchronized %{public}d/%{public}d sessions', synchronized, ids.length);
    } catch (_) {
      try { await update(localized($r('app.string.app_not_synced_open_the_app_27'))); } catch (_) { hilog.warn(0x0000, 'AgentGoTaskSurface', 'Manual card refresh failed'); }
    } finally { TaskSurfaceRuntime.refreshing.delete(formId); }
  }
  private schedule(): void {
    if (this.closed || this.publishTimer !== -1) return;
    this.publishTimer = setTimeout((): void => { this.publishTimer = -1; this.publish(); }, 250);
  }
  private publish(): void {
    if (this.closed || !this.workbench.isReady()) return;
    const state = this.workbench.snapshot();
    this.observations = this.observations.filter(item => state.tasks.some(task => task.id === item.taskId && !task.archived));
    const now = Date.now();
    const value = buildTaskSurface(state, this.observations, now);
    AppStorage.setOrCreate('taskSurfaceSnapshot', value);
    const semantic = taskSurfaceSemantic(value);
    if (semantic !== this.semantic || now - this.lastSavedAt >= 15000) {
      try {
        this.store.write(value); this.semantic = semantic; this.lastSavedAt = now;
        this.pendingForm = value; this.scheduleForms();
      } catch (_) { hilog.warn(0x0000, 'AgentGoTaskSurface', 'Could not persist task summary'); }
    }
    this.updateAgeTimer();
  }
  private updateAgeTimer(): void {
    const snapshot = TaskSurfaceRuntime.snapshot();
    const needsTimer = !this.closed && this.foregroundActive &&
      (snapshot.runningCount > 0 || surfaceRunning(snapshot.primary.state));
    if (!needsTimer && this.ageTimer !== -1) { clearInterval(this.ageTimer); this.ageTimer = -1; }
    if (needsTimer && this.ageTimer === -1) this.ageTimer = setInterval((): void => this.publish(), 15000);
  }
  private scheduleForms(): void {
    if (this.closed || this.formTimer !== -1) return;
    const delay = Math.max(0, 5000 - (Date.now() - this.lastFormAt));
    this.formTimer = setTimeout((): void => {
      this.formTimer = -1;
      const value = this.pendingForm; this.pendingForm = undefined;
      if (!value || this.closed) return;
      this.lastFormAt = Date.now();
      this.formQueue = this.formQueue.then(async (): Promise<void> => {
        if (this.closed) return;
        for (const id of this.store.forms()) {
          const card = this.store.formSettings(id);
          const data: TaskSurfaceFormBinding = { card: taskSurfaceFormData(value, Date.now(), card.dimension, card.list, id) };
          const binding = formBindingData.createFormBindingData(data);
          try { await formProvider.updateForm(id, binding); }
          catch (_) { hilog.warn(0x0000, 'AgentGoTaskSurface', 'Could not update a desktop task card'); }
        }
      }).catch((): void => { hilog.warn(0x0000, 'AgentGoTaskSurface', 'Desktop task card update failed'); });
    }, delay);
  }
  static dispose(): void {
    const current = TaskSurfaceRuntime.current; if (!current) return;
    current.closed = true; current.unsubscribe();
    AgentRuntime.manager().unsubscribe(current.listener); LocalAgentRuntime.manager().unsubscribe(current.listener);
    if (current.publishTimer !== -1) clearTimeout(current.publishTimer);
    if (current.ageTimer !== -1) clearInterval(current.ageTimer);
    if (current.formTimer !== -1) clearTimeout(current.formTimer);
    // A closed process cannot attest that a previously running task is still live.
    const value = TaskSurfaceRuntime.snapshot();
    if (value.runningCount > 0 || surfaceRunning(value.primary.state)) {
      try { current.store.write(freshTaskSurface(value, value.generatedAt + TASK_SURFACE_FRESH_MS)); } catch (_) {}
    }
    TaskSurfaceRuntime.current = undefined;
  }
}
