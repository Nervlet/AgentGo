import { HostProfile } from '../ssh/HostProfile';
import { PersistedWorkbench, TaskSession, ProjectWorkspace, TaskDeletion, isGlobalTask } from './WorkbenchModels';
import { deleteArchivedTask, copyTaskSession } from './WorkbenchManagement';
const deleting: Set<string> = new Set<string>();
export function sessionDeletionPending(id: string, task?: TaskSession): boolean { return deleting.has(id) || !!task?.deletion; }
export interface SessionDeletionEffects {
  snapshot: () => PersistedWorkbench;
  commit: (base: PersistedWorkbench, next: PersistedWorkbench) => Promise<void>;
  eraseRemote: (task: TaskSession, host: HostProfile) => Promise<void>;
  eraseLocal: (task: TaskSession) => Promise<void>;
  assertIdle?: (task: TaskSession) => void;
  release: (task: TaskSession, workspaces: ProjectWorkspace[]) => void;
}
interface DeletionError extends Error { code?: string; }
async function saveProgress(id: string, progress: TaskDeletion | undefined, effects: SessionDeletionEffects): Promise<void> {
  const base = effects.snapshot();
  const tasks = base.tasks.map((task: TaskSession): TaskSession => {
    if (task.id !== id) return task;
    const next = copyTaskSession(task); next.deletion = progress; return next;
  });
  await effects.commit(base, { version: base.version, hosts: base.hosts, projects: base.projects, tasks,
    workspaces: base.workspaces, selectedTaskId: base.selectedTaskId, setupDraft: base.setupDraft, projectNavigation: base.projectNavigation });
}
/** Durable intent precedes the RPC. A lost reply repeats the same idempotent remote deletion. */
export async function deleteSessionEverywhere(id: string, effects: SessionDeletionEffects): Promise<void> {
  if (deleting.has(id)) throw new Error('此会话正在删除，请稍候');
  deleting.add(id);
  try {
    const base = effects.snapshot(); const task = base.tasks.find((t: TaskSession) => t.id === id);
    if (!task) throw new Error('此会话已不存在');
    deleteArchivedTask(base, id); // Validate without removing the saved record yet.
    const host = isGlobalTask(task) ? undefined : base.hosts.find((h: HostProfile) => h.id === task.hostId && !h.removed);
    if (!task.deletion) {
      effects.assertIdle?.(task);
      await saveProgress(id, host ? { stage: 'remote_pending', hostname: host.hostname, port: host.port, username: host.username } :
        { stage: 'local_pending' }, effects);
    }
    const progress = effects.snapshot().tasks.find((t: TaskSession) => t.id === id)?.deletion;
    if (!progress) throw new Error('删除进度未保存，请重试');
    if (progress.stage === 'remote_pending') {
      if (host) {
        if (host.hostname !== progress.hostname || host.port !== progress.port || host.username !== progress.username)
          throw new Error('原 SSH 地址已修改，请还原地址后继续清理');
        try { await effects.eraseRemote(task, host); }
        catch (error) {
          // A definite server rejection performed no deletion and must allow recovery to stop the run.
          if ((error as DeletionError).code === 'RUN_ACTIVE') await saveProgress(id, undefined, effects);
          throw error as Error;
        }
      }
      await saveProgress(id, { stage: 'local_pending', hostname: host ? progress.hostname : undefined,
        port: host ? progress.port : undefined, username: host ? progress.username : undefined }, effects);
    }
    await effects.eraseLocal(task);
    const current = effects.snapshot(); const next = deleteArchivedTask(current, id);
    await effects.commit(current, next);
    const saved = effects.snapshot();
    effects.release(task, current.workspaces.filter((w: ProjectWorkspace) => !saved.workspaces.some((n: ProjectWorkspace) => n.id === w.id)));
  } finally { deleting.delete(id); }
}

/** Capture explicit IDs before starting; successes remain deleted and each failed record stays retryable. */
export async function deleteArchivedSessions(ids: string[], effects: SessionDeletionEffects): Promise<void> {
  const failures: string[] = []; let completed: number = 0;
  for (const id of ids) {
    const task = effects.snapshot().tasks.find((t: TaskSession) => t.id === id);
    if (!task) continue;
    try { await deleteSessionEverywhere(id, effects); completed += 1; }
    catch (error) { failures.push('「' + task.title + '」：' + ((error as Error).message || '删除未完成')); }
  }
  if (failures.length) throw new Error('已删除 ' + completed + ' 个，' + failures.length + ' 个未完成。\n' + failures.join('\n'));
}
