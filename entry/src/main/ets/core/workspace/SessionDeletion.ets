import { HostProfile } from '../ssh/HostProfile';
import { PersistedWorkbench, TaskSession, ProjectWorkspace, isGlobalTask } from './WorkbenchModels';
import { deleteArchivedTask } from './WorkbenchManagement';
const deleting: Set<string> = new Set<string>();
export function sessionDeletionPending(id: string): boolean { return deleting.has(id); }
export interface SessionDeletionEffects {
  snapshot: () => PersistedWorkbench;
  commit: (base: PersistedWorkbench, next: PersistedWorkbench) => Promise<void>;
  eraseRemote: (task: TaskSession, host: HostProfile) => Promise<void>;
  eraseLocal: (task: TaskSession) => Promise<void>;
  release: (task: TaskSession, workspaces: ProjectWorkspace[]) => void;
}
/** Erase the authoritative record first. A failed step leaves the archive available for an idempotent retry. */
export async function deleteSessionEverywhere(id: string, effects: SessionDeletionEffects): Promise<void> {
  if (deleting.has(id)) throw new Error('此会话正在删除，请稍候');
  deleting.add(id);
  try {
    const base = effects.snapshot(); const task = base.tasks.find((t: TaskSession) => t.id === id);
    if (!task) throw new Error('此会话已不存在');
    const next = deleteArchivedTask(base, id);
    if (!isGlobalTask(task)) {
      const host = base.hosts.find((h: HostProfile) => h.id === task.hostId && !h.removed);
      if (!host) throw new Error('原 SSH 连接已移除，无法确认远程删除；请先恢复该连接');
      await effects.eraseRemote(task, host);
    }
    await effects.eraseLocal(task);
    await effects.commit(base, next);
    effects.release(task, base.workspaces.filter((w: ProjectWorkspace) => !next.workspaces.some((n: ProjectWorkspace) => n.id === w.id)));
  } finally { deleting.delete(id); }
}
