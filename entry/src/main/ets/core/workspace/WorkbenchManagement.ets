import { localized } from '../../shared/i18n/Localization';
import { PersistedWorkbench, TaskSession, ProjectProfile, ProjectWorkspace, workspaceKey, copyTaskForkDraft, copyTaskForkOrigin, copyTaskDeletion, isTaskDraft, isGlobalTask } from './WorkbenchModels';

import { copyAgentWorkspace } from '../agent/AgentWorkspace';

function checkedName(value: string, label: string): string {
  const name = value.trim();
  if (!name || /[\r\n\0]/.test(name)) throw new Error(localized($r('app.string.workspace_enter_a_valid_1_s'), label));
  if (name.length > 80) throw new Error(localized($r('app.string.workspace_1_s_cannot_exceed_80_characters'), label));
  return name;
}

export function copyTaskSession(task: TaskSession): TaskSession {
  return { id: task.id, scope: task.scope, title: task.title, titleSource: task.titleSource, titleRevision: task.titleRevision, hostId: task.hostId, project: task.project,
    projectId: task.projectId, locationId: task.locationId, directory: task.directory, projectDirectory: task.projectDirectory, workspace: copyAgentWorkspace(task.workspace),
    agent: task.agent, status: task.status, draft: task.draft, attachments: task.attachments?.slice(), messages: task.messages.slice(),
    forkDraft: copyTaskForkDraft(task.forkDraft), forkOrigin: copyTaskForkOrigin(task.forkOrigin), remoteHistory: task.remoteHistory,
    reviewed: task.reviewed, unreadReplyId: task.unreadReplyId, agentRunId: task.agentRunId,
    lastSentOrder: task.lastSentOrder, agentRunStartedAt: task.agentRunStartedAt, lastMessageAt: task.lastMessageAt, archived: task.archived, deletion: copyTaskDeletion(task.deletion), pinned: task.pinned };
}

export function copyProjectProfile(project: ProjectProfile): ProjectProfile {
  return { id: project.id, name: project.name,
    locations: project.locations.slice(), defaultLocationId: project.defaultLocationId };
}

export function saveProjectProfile(state: PersistedWorkbench, project: ProjectProfile): PersistedWorkbench {
  const projects = state.projects.some((item: ProjectProfile) => item.id === project.id) ?
    state.projects.map((item: ProjectProfile) => item.id === project.id ? project : item) : state.projects.concat([project]);
  const tasks = state.tasks.map((item: TaskSession): TaskSession => {
    if (item.projectId !== project.id) return item;
    const task = copyTaskSession(item); task.project = project.name; return task;
  });
  return { version: state.version, hosts: state.hosts, tasks, projects, workspaces: state.workspaces,
    selectedTaskId: state.selectedTaskId, setupDraft: state.setupDraft, projectNavigation: state.projectNavigation };
}

function taskVisible(task: TaskSession, projects: ProjectProfile[]): boolean {
  return task.archived !== true && (task.scope === 'global' || projects.some((project: ProjectProfile) =>
    project.id === task.projectId));
}

function updatedState(state: PersistedWorkbench, tasks: TaskSession[], projects: ProjectProfile[],
  workspaces: ProjectWorkspace[] = state.workspaces): PersistedWorkbench {
  const current = tasks.find((task: TaskSession) => task.id === state.selectedTaskId);
  const selectedTaskId = current && taskVisible(current, projects) ? current.id :
    (tasks.find((task: TaskSession) => taskVisible(task, projects))?.id ?? '');
  const navigation = state.projectNavigation;
  return { version: state.version, hosts: state.hosts, tasks, projects, workspaces,
    selectedTaskId, setupDraft: state.setupDraft, projectNavigation: navigation ? {
      collapsedHostIds: navigation.collapsedHostIds.slice(),
      collapsedProjectIds: navigation.collapsedProjectIds.filter((id: string) => projects.some((project: ProjectProfile) => project.id === id)),
      recentTaskIds: navigation.recentTaskIds?.filter((id: string) => tasks.some((task: TaskSession) => task.id === id)),
      recentCollapsed: navigation.recentCollapsed, pinnedCollapsed: navigation.pinnedCollapsed,
      remoteCollapsed: navigation.remoteCollapsed, globalCollapsed: navigation.globalCollapsed
    } : undefined };
}

export function renameTask(state: PersistedWorkbench, taskId: string, title: string): PersistedWorkbench {
  const target = state.tasks.find((task: TaskSession) => task.id === taskId);
  if (!target) return state;
  if (target.deletion) throw new Error(localized($r('app.string.workspace_session_deletion_is_incomplete_continue_cleanup')));
  const name = checkedName(title, localized($r('app.string.workspace_session_name')));
  if (name === target.title && target.titleSource === 'manual') return state;
  const next = copyTaskSession(target); next.title = name; next.titleSource = 'manual'; next.titleRevision = (target.titleRevision ?? 0) + 1;
  const tasks = state.tasks.map((task: TaskSession) => task.id === taskId ? next : task);
  // Renaming a history item must not navigate away from the item being read.
  return { version: state.version, hosts: state.hosts, tasks, projects: state.projects, workspaces: state.workspaces,
    selectedTaskId: state.selectedTaskId, setupDraft: state.setupDraft, projectNavigation: state.projectNavigation };
}

export function sessionLocationAvailable(state: PersistedWorkbench, task: TaskSession): boolean {
  if (isGlobalTask(task)) return true;
  if (!state.hosts.some(host => host.id === task.hostId && !host.removed)) return false;
  return state.projects.some((project: ProjectProfile) => project.id === task.projectId && project.locations.some(location =>
    location.id === task.locationId && location.hostId === task.hostId &&
      location.directory === (task.projectDirectory ?? task.directory) && !location.retired));
}

export function setTaskArchived(state: PersistedWorkbench, taskId: string, archived: boolean): PersistedWorkbench {
  const target = state.tasks.find((task: TaskSession) => task.id === taskId);
  if (!target) return state;
  if (target.deletion) throw new Error(localized($r('app.string.workspace_session_deletion_is_incomplete_continue_cleanup')));
  if (!archived && !sessionLocationAvailable(state, target))
    throw new Error(localized($r('app.string.workspace_the_original_ssh_connection_was_removed_only_local')));
  if (archived && (target.status === 'running' || target.attachments?.some((file) => file.status === 'uploading') ||
    target.forkDraft?.targetTaskId || (target.forkOrigin && !target.forkOrigin.contextReady)))
    throw new Error(localized($r('app.string.workspace_this_session_is_running_or_has_pending_actions')));
  if ((target.archived === true) === archived) return state;
  const next = copyTaskSession(target); next.archived = archived;
  if (archived) next.pinned = false;
  const result = updatedState(state, state.tasks.map((task: TaskSession) => task.id === taskId ? next : task), state.projects);
  // Recovery reveals a row only. Explicit selection controls reconnect/resume, including an empty workbench.
  if (!archived) result.selectedTaskId = state.selectedTaskId;
  return result;
}

export function setTaskPinned(state: PersistedWorkbench, taskId: string, pinned: boolean): PersistedWorkbench {
  const target = state.tasks.find((task: TaskSession) => task.id === taskId);
  if (!target) return state;
  if (target.deletion) throw new Error(localized($r('app.string.workspace_session_deletion_is_incomplete_continue_cleanup')));
  if (pinned && (!taskVisible(target, state.projects) || isTaskDraft(target)))
    throw new Error(localized($r('app.string.workspace_only_started_unarchived_sessions_can_be_pinned')));
  if ((target.pinned === true) === pinned) return state;
  const next = copyTaskSession(target); next.pinned = pinned;
  // Pinning is organization only and never switches the selected conversation.
  return { version: state.version, hosts: state.hosts, projects: state.projects,
    tasks: state.tasks.map((task: TaskSession) => task.id === taskId ? next : task),
    workspaces: state.workspaces, selectedTaskId: state.selectedTaskId,
    setupDraft: state.setupDraft, projectNavigation: state.projectNavigation };
}

export function renameProject(state: PersistedWorkbench, projectId: string, name: string): PersistedWorkbench {
  const target = state.projects.find((project: ProjectProfile) => project.id === projectId);
  if (!target) return state;
  const title = checkedName(name, localized($r('app.string.workspace_project_name')));
  if (title === target.name) return state;
  const next = copyProjectProfile(target); next.name = title;
  const tasks = state.tasks.map((task: TaskSession): TaskSession => {
    if (task.projectId !== projectId) return task;
    const renamed = copyTaskSession(task); renamed.project = title; return renamed;
  });
  return { version: state.version, hosts: state.hosts, tasks,
    projects: state.projects.map((project: ProjectProfile) => project.id === projectId ? next : project),
    workspaces: state.workspaces, selectedTaskId: state.selectedTaskId, setupDraft: state.setupDraft, projectNavigation: state.projectNavigation };
}

/** A project action selects sessions; drafts and the project binding have no archive state. */
export function projectArchiveTargets(state: PersistedWorkbench, projectId: string, archived: boolean): TaskSession[] {
  return state.tasks.filter((task: TaskSession) => task.projectId === projectId &&
    (archived ? !task.archived && !isTaskDraft(task) : task.archived === true));
}

export function setTasksArchived(state: PersistedWorkbench, ids: string[], archived: boolean): PersistedWorkbench {
  let next = state;
  for (const id of ids) {
    if (!state.tasks.some((task: TaskSession) => task.id === id)) throw new Error(localized($r('app.string.workspace_the_selected_session_no_longer_exists_refresh_and')));
    next = setTaskArchived(next, id, archived);
  }
  return next;
}

function withoutUnusedWorkspaces(state: PersistedWorkbench, remaining: TaskSession[], projects: ProjectProfile[], affectedKeys: string[]): ProjectWorkspace[] {
  return state.workspaces.filter((workspace: ProjectWorkspace) => !workspace.hostId || !affectedKeys.includes(workspace.id) ||
    remaining.some((task: TaskSession) => workspaceKey(task.hostId, task.directory) === workspace.id) ||
    projects.some((project: ProjectProfile) => project.locations.some((location) => workspaceKey(location.hostId, location.directory) === workspace.id)));
}

/** Archiving retains data; explicit history cleanup removes the selected record. */
export function deleteArchivedTask(state: PersistedWorkbench, taskId: string): PersistedWorkbench {
  const target = state.tasks.find((task: TaskSession) => task.id === taskId);
  if (!target) return state;
  if (target.archived !== true) throw new Error(localized($r('app.string.workspace_archive_the_session_before_clearing_its_history')));
  const tasks = state.tasks.filter((task: TaskSession) => task.id !== taskId);
  // Only the project affected by this explicit deletion is pruned. A newly created empty project remains.
  const projects = state.projects.filter((project: ProjectProfile) => project.id !== target.projectId ||
    tasks.some((task: TaskSession) => task.projectId === project.id));
  const workspaces = withoutUnusedWorkspaces(state, tasks, projects, [workspaceKey(target.hostId, target.directory)]);
  return updatedState(state, tasks, projects, workspaces);
}
