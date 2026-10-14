import { localized } from '../shared/i18n/Localization';
import { ApplicationWorkbench } from '../core/application/ApplicationWorkbench';
import { AgentRuntime } from '../core/agent/AgentRuntime';
import { LocalAgentRuntime } from '../core/agent/local/LocalAgentRuntime';
import { SshRuntime } from '../core/ssh/SshRuntime';
import { HostProfile } from '../core/ssh/HostProfile';
import { PersistedWorkbench, ProjectWorkspace, TaskSession, ToolSession, isGlobalTask } from '../core/workspace/WorkbenchModels';
import { TaskAttachment } from '../core/workspace/TaskAttachment';
import { renameTask, renameProject } from '../core/workspace/WorkbenchManagement';
import { deleteSessionEverywhere, deleteArchivedSessions, SessionDeletionEffects } from '../core/workspace/SessionDeletion';
import { TerminalViewStateStore } from '../features/terminal/service/TerminalViewStateStore';

export type HistoryAction = 'save' | 'archive' | 'restore' | 'delete';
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

async function removeUnsharedAttachments(task: TaskSession, remaining: TaskSession[],
  removeAttachment: (id: string) => Promise<void>): Promise<void> {
  const files = (task.attachments ?? []).concat(task.forkDraft?.originalAttachments ?? []);
  for (const file of files) {
    const shared = remaining.some((other: TaskSession) =>
      ((other.attachments ?? []).concat(other.forkDraft?.originalAttachments ?? [])).some((item: TaskAttachment) => item.id === file.id));
    if (!shared) await removeAttachment(file.id);
  }
}

/** Coordinates persisted history changes with runtime cleanup; navigation stays with the caller. */
export class WorkbenchHistory {
  /** Called after durable connection removal. Closing local clients leaves remote runs intact. */
  static async releaseRemovedHost(before: PersistedWorkbench, next: PersistedWorkbench, hostId: string,
    removeAttachment: (id: string) => Promise<void>): Promise<void> {
    releaseWorkspaces(before.workspaces.filter((workspace: ProjectWorkspace) => workspace.hostId === hostId));
    const removed = before.tasks.filter((task: TaskSession) => !isGlobalTask(task) && task.hostId === hostId);
    removed.forEach((task: TaskSession) => AgentRuntime.manager().forget(task.id));
    for (const task of removed) await removeUnsharedAttachments(task, next.tasks, removeAttachment);
  }

  static async edit(store: ApplicationWorkbench, before: PersistedWorkbench, edit: HistoryEdit): Promise<void> {
    if (edit.action !== 'save') throw new Error(localized($r('app.string.app_use_the_session_archive_and_deletion_controls_28')));
    const name = edit.kind === 'project' ? before.projects.find((item) => item.id === edit.id)?.name :
      before.tasks.find((item) => item.id === edit.id)?.title;
    if (edit.action === 'save' && name !== edit.baselineName)
      throw new Error(localized($r('app.string.app_the_name_was_changed_elsewhere_your_input_is_preserved_29')));
    const next = edit.kind === 'project' ? renameProject(before, edit.id, edit.name) : renameTask(before, edit.id, edit.name);
    await store.commit(before, next);
  }

  static async deleteSession(store: ApplicationWorkbench, id: string,
    removeAttachment: (id: string) => Promise<void>): Promise<void> {
    await deleteSessionEverywhere(id, WorkbenchHistory.deletionEffects(store, removeAttachment));
  }
  static async deleteSessions(store: ApplicationWorkbench, ids: string[], removeAttachment: (id: string) => Promise<void>): Promise<void> {
    await deleteArchivedSessions(ids, WorkbenchHistory.deletionEffects(store, removeAttachment));
  }
  private static deletionEffects(store: ApplicationWorkbench, removeAttachment: (id: string) => Promise<void>): SessionDeletionEffects {
    return {
      snapshot: () => store.snapshot(), commit: (base: PersistedWorkbench, next: PersistedWorkbench) => store.commit(base, next),
      eraseRemote: (task: TaskSession, host: HostProfile) => AgentRuntime.manager().deleteRemoteSession(task, host),
      assertIdle: (task: TaskSession): void => {
        if (isGlobalTask(task)) LocalAgentRuntime.manager().assertCanForget(task.id);
        else if (store.snapshot().hosts.some((host: HostProfile) => host.id === task.hostId && !host.removed))
          AgentRuntime.manager().assertCanArchive(task.id);
        if (task.attachments?.some((file: TaskAttachment) => file.status === 'uploading')) throw new Error(localized($r('app.string.app_finish_uploading_attachments_first_30')));
      },
      eraseLocal: async (task: TaskSession): Promise<void> => {
        if (isGlobalTask(task)) await LocalAgentRuntime.manager().forget(task.id);
        else AgentRuntime.manager().eraseLocalHistory(task.id);
        await removeUnsharedAttachments(task, store.snapshot().tasks.filter((other: TaskSession) => other.id !== task.id), removeAttachment);
      },
      release: (_task: TaskSession, workspaces: ProjectWorkspace[]) => releaseWorkspaces(workspaces)
    };
  }
}
