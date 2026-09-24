import { ApplicationWorkbench } from '../core/application/ApplicationWorkbench';
import { AgentRuntime } from '../core/agent/AgentRuntime';
import { LocalAgentRuntime } from '../core/agent/local/LocalAgentRuntime';
import { SshRuntime } from '../core/ssh/SshRuntime';
import { HostProfile } from '../core/ssh/HostProfile';
import { PersistedWorkbench, ProjectWorkspace, TaskSession, ToolSession, isGlobalTask } from '../core/workspace/WorkbenchModels';
import { TaskAttachment } from '../core/workspace/TaskAttachment';
import { renameTask, renameProject, setTaskArchived, setProjectArchived,
  deleteArchivedTask, deleteArchivedProject } from '../core/workspace/WorkbenchManagement';
import { deleteSessionEverywhere } from '../core/workspace/SessionDeletion';
import { TerminalViewStateStore } from '../features/terminal/service/TerminalViewStateStore';

export type HistoryAction = 'save' | 'archive' | 'delete';
export interface HistoryEdit {
  kind: 'project' | 'task';
  id: string;
  action: HistoryAction;
  name: string;
  baselineName: string;
}

function releaseWorkspaces(workspaces: ProjectWorkspace[]): void {
  workspaces.forEach((workspace: ProjectWorkspace) => workspace.tabs.forEach((tab: ToolSession) => {
    if (tab.kind === 'terminal') { SshRuntime.manager().close(tab.id); TerminalViewStateStore.remove(tab.id); }
  }));
}

/** Coordinates persisted history changes with runtime cleanup; navigation stays with the caller. */
export class WorkbenchHistory {
  static async edit(store: ApplicationWorkbench, before: PersistedWorkbench, edit: HistoryEdit): Promise<void> {
    const target = edit.kind === 'project' ? before.projects.find((item) => item.id === edit.id) :
      before.tasks.find((item) => item.id === edit.id);
    const name = edit.kind === 'project' ? before.projects.find((item) => item.id === edit.id)?.name :
      before.tasks.find((item) => item.id === edit.id)?.title;
    if (edit.action === 'save' && name !== edit.baselineName)
      throw new Error('名称已在其他位置修改，当前输入已保留；请重新打开后合并');
    let next: PersistedWorkbench;
    if (edit.action === 'save') next = edit.kind === 'project' ? renameProject(before, edit.id, edit.name) : renameTask(before, edit.id, edit.name);
    else if (edit.action === 'archive') next = edit.kind === 'project' ? setProjectArchived(before, edit.id, !target?.archived) : setTaskArchived(before, edit.id, !target?.archived);
    else next = edit.kind === 'project' ? deleteArchivedProject(before, edit.id) : deleteArchivedTask(before, edit.id);
    const removed = before.tasks.filter((task: TaskSession) => !next.tasks.some((item: TaskSession) => item.id === task.id));
    removed.forEach((task: TaskSession) => {
      if (isGlobalTask(task)) LocalAgentRuntime.manager().assertCanForget(task.id);
      else AgentRuntime.manager().assertCanForget(task.id);
    });
    await store.commit(before, next);
    removed.forEach((task: TaskSession) => {
      if (isGlobalTask(task)) LocalAgentRuntime.manager().forget(task.id);
      else AgentRuntime.manager().forget(task.id);
    });
    releaseWorkspaces(before.workspaces.filter((workspace: ProjectWorkspace) => !next.workspaces.some((item: ProjectWorkspace) => item.id === workspace.id)));
  }

  static async deleteSession(store: ApplicationWorkbench, id: string,
    removeAttachment: (id: string) => Promise<void>): Promise<void> {
    await deleteSessionEverywhere(id, {
      snapshot: () => store.snapshot(), commit: (base: PersistedWorkbench, next: PersistedWorkbench) => store.commit(base, next),
      eraseRemote: (task: TaskSession, host: HostProfile) => AgentRuntime.manager().deleteRemoteSession(task, host),
      eraseLocal: async (task: TaskSession): Promise<void> => {
        if (isGlobalTask(task)) LocalAgentRuntime.manager().forget(task.id);
        else AgentRuntime.manager().eraseLocalHistory(task.id);
        const files = (task.attachments ?? []).concat(task.forkDraft?.originalAttachments ?? []);
        for (const file of files) {
          const shared = store.snapshot().tasks.some((other: TaskSession) => other.id !== task.id &&
            ((other.attachments ?? []).concat(other.forkDraft?.originalAttachments ?? [])).some((item: TaskAttachment) => item.id === file.id));
          if (!shared) await removeAttachment(file.id);
        }
      },
      release: (_task: TaskSession, workspaces: ProjectWorkspace[]) => releaseWorkspaces(workspaces)
    });
  }
}
