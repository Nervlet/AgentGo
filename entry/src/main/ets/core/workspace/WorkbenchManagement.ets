import { PersistedWorkbench, TaskSession, ProjectProfile, ProjectLocation, ProjectWorkspace, workspaceKey, copyTaskForkDraft, copyTaskForkOrigin, isTaskDraft } from './WorkbenchModels';

function checkedName(value: string, label: string): string {
  const name = value.trim();
  if (!name || /[\r\n\0]/.test(name)) throw new Error('请输入有效的' + label);
  if (name.length > 80) throw new Error(label + '不能超过 80 个字符');
  return name;
}

export function copyTaskSession(task: TaskSession): TaskSession {
  return { id: task.id, scope: task.scope, title: task.title, titleSource: task.titleSource, titleRevision: task.titleRevision, hostId: task.hostId, project: task.project,
    projectId: task.projectId, locationId: task.locationId, directory: task.directory,
    agent: task.agent, status: task.status, draft: task.draft, attachments: task.attachments?.slice(), messages: task.messages.slice(),
    forkDraft: copyTaskForkDraft(task.forkDraft), forkOrigin: copyTaskForkOrigin(task.forkOrigin),
    reviewed: task.reviewed, unreadReplyId: task.unreadReplyId, agentRunId: task.agentRunId,
    lastSentOrder: task.lastSentOrder, agentRunStartedAt: task.agentRunStartedAt, archived: task.archived, pinned: task.pinned };
}

export function copyProjectProfile(project: ProjectProfile): ProjectProfile {
  return { id: project.id, name: project.name, archived: project.archived,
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
    project.id === task.projectId && project.archived !== true));
}

/** Historical sessions with a removed connection remain discoverable. */
export function activeWorkbenchTasks(state: PersistedWorkbench): TaskSession[] {
  return state.tasks.filter((task: TaskSession) => taskVisible(task, state.projects));
}

function updatedState(state: PersistedWorkbench, tasks: TaskSession[], projects: ProjectProfile[],
  workspaces: ProjectWorkspace[] = state.workspaces): PersistedWorkbench {
  const current = tasks.find((task: TaskSession) => task.id === state.selectedTaskId);
  const selectedTaskId = current && taskVisible(current, projects) ? current.id :
    (tasks.find((task: TaskSession) => taskVisible(task, projects))?.id ?? '');
  return { version: state.version, hosts: state.hosts, tasks, projects, workspaces,
    selectedTaskId, setupDraft: state.setupDraft, projectNavigation: state.projectNavigation };
}

export function renameTask(state: PersistedWorkbench, taskId: string, title: string): PersistedWorkbench {
  const target = state.tasks.find((task: TaskSession) => task.id === taskId);
  if (!target) return state;
  const name = checkedName(title, '会话名称');
  if (name === target.title && target.titleSource === 'manual') return state;
  const next = copyTaskSession(target); next.title = name; next.titleSource = 'manual'; next.titleRevision = (target.titleRevision ?? 0) + 1;
  const tasks = state.tasks.map((task: TaskSession) => task.id === taskId ? next : task);
  // Renaming a history item must not navigate away from the item being read.
  return { version: state.version, hosts: state.hosts, tasks, projects: state.projects, workspaces: state.workspaces,
    selectedTaskId: state.selectedTaskId, setupDraft: state.setupDraft, projectNavigation: state.projectNavigation };
}

export function setTaskArchived(state: PersistedWorkbench, taskId: string, archived: boolean): PersistedWorkbench {
  const target = state.tasks.find((task: TaskSession) => task.id === taskId);
  if (!target) return state;
  if (!archived && state.projects.some((project: ProjectProfile) => project.id === target.projectId && project.archived))
    throw new Error('请先恢复所属项目，再恢复会话');
  if ((target.archived === true) === archived) return state;
  const next = copyTaskSession(target); next.archived = archived;
  if (archived) next.pinned = false;
  return updatedState(state, state.tasks.map((task: TaskSession) => task.id === taskId ? next : task), state.projects);
}

export function setTaskPinned(state: PersistedWorkbench, taskId: string, pinned: boolean): PersistedWorkbench {
  const target = state.tasks.find((task: TaskSession) => task.id === taskId);
  if (!target) return state;
  if (pinned && (!taskVisible(target, state.projects) || isTaskDraft(target)))
    throw new Error('只能置顶未归档且已开始的会话');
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
  const title = checkedName(name, '项目名称');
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

export function setProjectArchived(state: PersistedWorkbench, projectId: string, archived: boolean): PersistedWorkbench {
  const target = state.projects.find((project: ProjectProfile) => project.id === projectId);
  if (!target || (target.archived === true) === archived) return state;
  const next = copyProjectProfile(target); next.archived = archived;
  return updatedState(state, state.tasks,
    state.projects.map((project: ProjectProfile) => project.id === projectId ? next : project));
}

function withoutUnusedWorkspaces(state: PersistedWorkbench, remaining: TaskSession[], affectedKeys: string[]): ProjectWorkspace[] {
  return state.workspaces.filter((workspace: ProjectWorkspace) => !affectedKeys.includes(workspace.id) ||
    remaining.some((task: TaskSession) => workspaceKey(task.hostId, task.directory) === workspace.id));
}

/** Only explicit history cleanup deletes data. Connection removal and archiving do not. */
export function deleteArchivedTask(state: PersistedWorkbench, taskId: string): PersistedWorkbench {
  const target = state.tasks.find((task: TaskSession) => task.id === taskId);
  if (!target) return state;
  const parent = state.projects.find((project: ProjectProfile) => project.id === target.projectId);
  if (target.archived !== true && parent?.archived !== true) throw new Error('请先归档会话，再清理历史');
  const tasks = state.tasks.filter((task: TaskSession) => task.id !== taskId);
  const workspaces = withoutUnusedWorkspaces(state, tasks, [workspaceKey(target.hostId, target.directory)]);
  return updatedState(state, tasks, state.projects, workspaces);
}

export function deleteArchivedProject(state: PersistedWorkbench, projectId: string): PersistedWorkbench {
  const target = state.projects.find((project: ProjectProfile) => project.id === projectId);
  if (!target) return state;
  if (target.archived !== true) throw new Error('请先归档项目，再清理历史');
  const removed = state.tasks.filter((task: TaskSession) => task.projectId === projectId);
  const tasks = state.tasks.filter((task: TaskSession) => task.projectId !== projectId);
  const affectedKeys = target.locations.map((location: ProjectLocation) => workspaceKey(location.hostId, location.directory))
    .concat(removed.map((task: TaskSession) => workspaceKey(task.hostId, task.directory)));
  const workspaces = withoutUnusedWorkspaces(state, tasks, affectedKeys);
  return updatedState(state, tasks, state.projects.filter((project: ProjectProfile) => project.id !== projectId), workspaces);
}
