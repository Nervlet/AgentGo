import { localized } from '../../shared/i18n/Localization';
import { PersistedWorkbench, ProjectProfile, ProjectLocation, TaskSession, ProjectWorkspace, emptyWorkbench } from '../workspace/WorkbenchModels';
import { HostProfile } from '../ssh/HostProfile';

export interface WorkbenchPersistence {
  load(): Promise<PersistedWorkbench>;
  save(state: PersistedWorkbench): Promise<void>;
}
export type ApplicationChangeSource = 'load' | 'ui' | 'command' | 'rollback';
export type ApplicationStateListener = (state: PersistedWorkbench, source: ApplicationChangeSource) => void;

function equalValue(a: Object | undefined, b: Object | undefined): boolean {
  return a === b || JSON.stringify(a) === JSON.stringify(b);
}

/** Merge only edited fields. Streaming messages and composer drafts are independent of a rename. */
function mergeRecord(base: Object, next: Object, current: Object, rollback: boolean): Object {
  const before = base as Record<string, Object | undefined>;
  const after = next as Record<string, Object | undefined>;
  const live = current as Record<string, Object | undefined>;
  const result: Record<string, Object | undefined> = {};
  Object.keys(live).forEach((key: string) => { result[key] = live[key]; });
  const keys = Object.keys(before).concat(Object.keys(after).filter((key: string) => !Object.keys(before).includes(key)));
  keys.forEach((key: string) => {
    if (equalValue(before[key], after[key])) return;
    if (!equalValue(live[key], before[key]) && !equalValue(live[key], after[key])) {
      if (rollback) return;
      throw new Error(localized($r('app.string.application_this_item_changed_elsewhere_refresh_and_retry')));
    }
    result[key] = after[key];
  });
  return result;
}
interface Identified { id: string; }
function mergeItems<T extends Identified>(base: T[], next: T[], current: T[], rollback: boolean): T[] {
  if (base === next) return current;
  let result = current.slice();
  base.forEach((before: T) => {
    const after = next.find((item: T) => item.id === before.id);
    const live = result.find((item: T) => item.id === before.id);
    if (!after) {
      if (!live) return;
      if (!equalValue(live, before)) {
        if (rollback) return;
        throw new Error(localized($r('app.string.application_this_item_changed_elsewhere_refresh_and_retry')));
      }
      result = result.filter((item: T) => item.id !== before.id); return;
    }
    if (equalValue(before, after)) return;
    if (!live) {
      if (rollback) return;
      throw new Error(localized($r('app.string.application_this_item_was_removed_refresh_and_retry')));
    }
    const merged = mergeRecord(before, after, live, rollback) as T;
    result = result.map((item: T) => item.id === before.id ? merged : item);
  });
  const added = next.filter((item: T) => !base.some((old: T) => old.id === item.id));
  const additions: T[] = [];
  added.forEach((item: T) => {
    if (result.some((live: T) => live.id === item.id)) {
      if (!rollback) throw new Error(localized($r('app.string.application_this_item_already_exists_refresh_and_retry')));
    } else additions.push(item);
  });
  const merged = additions.concat(result);
  const oldOrder = base.filter((item: T) => next.some((value: T) => value.id === item.id)).map((item: T) => item.id);
  const newOrder = next.filter((item: T) => base.some((value: T) => value.id === item.id)).map((item: T) => item.id);
  if (JSON.stringify(oldOrder) === JSON.stringify(newOrder)) return merged;
  const liveOrder = current.filter((item: T) => oldOrder.includes(item.id)).map((item: T) => item.id);
  if (JSON.stringify(liveOrder) !== JSON.stringify(oldOrder) && JSON.stringify(liveOrder) !== JSON.stringify(newOrder)) {
    if (rollback) return merged;
    throw new Error(localized($r('app.string.application_this_item_changed_elsewhere_refresh_and_retry')));
  }
  return next.flatMap((item: T) => merged.filter((value: T) => value.id === item.id))
    .concat(merged.filter((item: T) => !next.some((value: T) => value.id === item.id)));
}

export function mergeWorkbench(base: PersistedWorkbench, next: PersistedWorkbench,
  current: PersistedWorkbench, rollback: boolean = false): PersistedWorkbench {
  const result: PersistedWorkbench = {
    version: current.version,
    hosts: mergeItems(base.hosts, next.hosts, current.hosts, rollback),
    projects: mergeItems(base.projects, next.projects, current.projects, rollback),
    tasks: mergeItems(base.tasks, next.tasks, current.tasks, rollback),
    workspaces: mergeItems(base.workspaces, next.workspaces, current.workspaces, rollback),
    selectedTaskId: current.selectedTaskId, setupDraft: current.setupDraft, projectNavigation: current.projectNavigation
  };
  // Navigation is local to the user; a command may select a fallback only if the user has not moved on.
  if (base.selectedTaskId !== next.selectedTaskId && current.selectedTaskId === base.selectedTaskId) result.selectedTaskId = next.selectedTaskId;
  if (!equalValue(base.setupDraft, next.setupDraft) && equalValue(base.setupDraft, current.setupDraft)) result.setupDraft = next.setupDraft;
  if (!equalValue(base.projectNavigation, next.projectNavigation) && equalValue(base.projectNavigation, current.projectNavigation)) result.projectNavigation = next.projectNavigation;
  if (rollback) {
    // A user may have created a dependent draft while its new parent was being saved.
    // Keep that parent in memory instead of leaving a dangling reference that prevents all future saves.
    result.tasks.filter((task: TaskSession) => task.scope !== 'global').forEach((task: TaskSession) => {
      const project = result.projects.find((item: ProjectProfile) => item.id === task.projectId);
      if (project?.locations.some((location: ProjectLocation) => location.id === task.locationId &&
        location.hostId === task.hostId && location.directory === (task.projectDirectory ?? task.directory))) return;
      const live = current.projects.find((item: ProjectProfile) => item.id === task.projectId);
      if (live) result.projects = project ? result.projects.map((item: ProjectProfile) => item.id === live.id ? live : item) : result.projects.concat([live]);
    });
    const hostIds = result.projects.flatMap((project: ProjectProfile) => project.locations.map((location: ProjectLocation) => location.hostId))
      .concat(result.workspaces.map((workspace: ProjectWorkspace) => workspace.hostId));
    hostIds.forEach((id: string) => {
      if (result.hosts.some((host: HostProfile) => host.id === id)) return;
      const retained = current.hosts.find((host: HostProfile) => host.id === id);
      if (retained) result.hosts = result.hosts.concat([retained]);
    });
    if (result.selectedTaskId && !result.tasks.some((task: TaskSession) => task.id === result.selectedTaskId))
      result.selectedTaskId = result.tasks.find((task: TaskSession) => !task.archived)?.id ?? '';
  }
  // Project names are denormalized for display, including drafts created during an in-flight rename.
  result.tasks = result.tasks.map((task: TaskSession): TaskSession => {
    const project = result.projects.find((item: ProjectProfile) => item.id === task.projectId);
    if (!project || task.project === project.name) return task;
    const copied = mergeRecord(task, task, task, false) as TaskSession; copied.project = project.name; return copied;
  });
  return result;
}

/** Owns application data independently of any mounted page. All durable writes share one queue. */
export class ApplicationWorkbench {
  private durable: PersistedWorkbench = emptyWorkbench();
  private durableListeners: (() => void)[] = [];
  durableSnapshot(): PersistedWorkbench { return this.durable; }
  subscribePersistence(listener: () => void): () => void {
    this.durableListeners.push(listener);
    return () => { this.durableListeners = this.durableListeners.filter((item: () => void) => item !== listener); };
  }
  private persisted(state: PersistedWorkbench): void {
    this.durable = state;
    this.durableListeners.slice().forEach((listener: () => void) => { try { listener(); } catch (_) {} });
  }
  private current: PersistedWorkbench = emptyWorkbench();
  private loaded: boolean = false;
  private loading?: Promise<PersistedWorkbench>;
  private queue: Promise<void> = Promise.resolve();
  private listeners: ApplicationStateListener[] = [];
  private persistence: WorkbenchPersistence;
  constructor(persistence: WorkbenchPersistence) { this.persistence = persistence; }
  isReady(): boolean { return this.loaded; }
  snapshot(): PersistedWorkbench {
    const value = this.current;
    return { version: value.version, hosts: value.hosts, projects: value.projects, tasks: value.tasks,
      workspaces: value.workspaces, selectedTaskId: value.selectedTaskId, setupDraft: value.setupDraft,
      projectNavigation: value.projectNavigation };
  }
  async load(): Promise<PersistedWorkbench> {
    if (this.loaded) return this.snapshot();
    if (!this.loading) this.loading = this.persistence.load().then((state: PersistedWorkbench) => {
      this.loaded = true; this.persisted(state); this.publish(state, 'load'); return this.snapshot();
    }).finally(() => { this.loading = undefined; });
    return this.loading;
  }
  subscribe(listener: ApplicationStateListener): () => void {
    this.listeners.push(listener);
    return (): void => { this.listeners = this.listeners.filter((item: ApplicationStateListener) => item !== listener); };
  }
  private publish(state: PersistedWorkbench, source: ApplicationChangeSource): void {
    this.current = state;
    this.listeners.slice().forEach((listener: ApplicationStateListener) => { try { listener(this.snapshot(), source); } catch (_) {} });
  }
  stage(state: PersistedWorkbench): void {
    if (!this.loaded) throw new Error(localized($r('app.string.application_workbench_is_not_ready')));
    this.publish(state, 'ui');
  }
  private enqueue(action: () => Promise<void>): Promise<void> {
    const pending = this.queue.then(action); this.queue = pending.catch(() => {}); return pending;
  }
  save(state: PersistedWorkbench): Promise<void> {
    this.stage(state);
    return this.enqueue(async (): Promise<void> => {
      const value = this.snapshot(); await this.persistence.save(value); this.persisted(value);
    });
  }
  commit(base: PersistedWorkbench, next: PersistedWorkbench): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      if (!this.loaded) throw new Error(localized($r('app.string.application_workbench_is_not_ready')));
      const before = this.snapshot(); const candidate = mergeWorkbench(base, next, before);
      this.publish(candidate, 'command');
      try { await this.persistence.save(candidate); this.persisted(candidate); }
      catch (error) {
        // Undo only this command, retaining newer drafts, stream events and unrelated edits.
        this.publish(mergeWorkbench(candidate, before, this.snapshot(), true), 'rollback');
        throw error as Error;
      }
    });
  }
}
