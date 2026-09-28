import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession, ProjectNavigationState, isTaskDraft, MAX_RECENT_SESSIONS } from '../../../core/workspace/WorkbenchModels';

import { SessionActivityEntry, sessionActivity, activityInProgress } from '../../../core/workspace/SessionActivity';

export type ProjectSessionShortcut = '' | 'pinned' | 'recent' | 'active';

export interface ProjectHostGroup {
  id: string;
  host: HostProfile;
  projects: ProjectProfile[];
}

export interface ProjectNavigationRow {
  id: string;
  kind: 'host' | 'project' | 'task' | 'empty' | 'global' | 'pinned' | 'pinned-task' | 'pinned-empty' | 'remote' | 'separator' |
    'recent' | 'recent-task' | 'recent-empty' | 'active' | 'active-task';
  count?: number;
  unreadCount?: number;
  group?: ProjectHostGroup;
  project?: ProjectProfile;
  task?: TaskSession;
}

function shortcutVisible(task: TaskSession, projects: ProjectProfile[]): boolean {
  return !task.archived && !isTaskDraft(task) && (task.scope === 'global' ||
    projects.some((project: ProjectProfile) => project.id === task.projectId && !project.archived));
}

/** Explicit user visits/sends change MRU order; background stream events do not. */
export function rememberRecentSession(ids: string[], taskId: string, projects: ProjectProfile[], tasks: TaskSession[]): string[] {
  const task = tasks.find((item: TaskSession) => item.id === taskId);
  if (!task || !shortcutVisible(task, projects)) return ids;
  const next = [taskId].concat(ids.filter((id: string, index: number) => id !== taskId && ids.indexOf(id) === index &&
    tasks.some((item: TaskSession) => item.id === id && shortcutVisible(item, projects)))).slice(0, MAX_RECENT_SESSIONS);
  return next.length === ids.length && next.every((id: string, index: number) => id === ids[index]) ? ids : next;
}

export function recentSessionRows(hosts: HostProfile[], projects: ProjectProfile[], tasks: TaskSession[],
  ids: string[]): ProjectNavigationRow[] {
  const rows: ProjectNavigationRow[] = [];
  ids.forEach((id: string) => {
    const task = tasks.find((item: TaskSession) => item.id === id);
    if (!task || !shortcutVisible(task, projects) || rows.some((row: ProjectNavigationRow) => row.task?.id === id) ||
      rows.length >= MAX_RECENT_SESSIONS) return;
    const project = projects.find((item: ProjectProfile) => item.id === task.projectId);
    const host = hosts.find((item: HostProfile) => item.id === task.hostId);
    rows.push({ id: 'recent-task-' + task.id, kind: 'recent-task', task, project,
      group: host ? { id: host.id, host, projects: project ? [project] : [] } : undefined });
  });
  return rows;
}

/** Pinned conversations remain independent of the tree's expanded/collapsed state. */
export function pinnedSessionRows(hosts: HostProfile[], projects: ProjectProfile[], tasks: TaskSession[]): ProjectNavigationRow[] {
  return tasks.filter((task: TaskSession) => task.pinned === true && shortcutVisible(task, projects))
    .map((task: TaskSession): ProjectNavigationRow => {
      const project = projects.find((item: ProjectProfile) => item.id === task.projectId);
      const host = hosts.find((item: HostProfile) => item.id === task.hostId);
      return { id: 'pinned-task-' + task.id, kind: 'pinned-task', task, project,
        group: host ? { id: host.id, host, projects: project ? [project] : [] } : undefined };
    });
}

/** Sort a view, never the owning array: pins and legacy ties retain their established order. */
export function sentSessionOrder(tasks: TaskSession[]): TaskSession[] {
  const positions = new Map<string, number>();
  tasks.forEach((task: TaskSession, index: number) => positions.set(task.id, index));
  return tasks.slice().sort((left: TaskSession, right: TaskSession) =>
    (right.lastSentOrder ?? 0) - (left.lastSentOrder ?? 0) || positions.get(left.id)! - positions.get(right.id)!);
}

interface ActiveSessionCandidate { task: TaskSession; priority: number; startedAt: number; index: number; }

/** Human attention first; newest run/preparation first otherwise. Tokens and visits never change these keys. */
export function activeSessionRows(hosts: HostProfile[], projects: ProjectProfile[], tasks: TaskSession[],
  activities: SessionActivityEntry[]): ProjectNavigationRow[] {
  const states = new Map<string, SessionActivityEntry>();
  activities.forEach((entry: SessionActivityEntry) => { if (!states.has(entry.taskId)) states.set(entry.taskId, entry); });
  const active: ActiveSessionCandidate[] = [];
  tasks.forEach((task: TaskSession, index: number) => {
    if (!shortcutVisible(task, projects)) return;
    const entry = states.get(task.id), state = entry?.state ?? sessionActivity(task);
    if (activityInProgress(state)) active.push({ task, index, priority: state === 'attention' ? 1 : 0,
      startedAt: entry?.startedAt ?? task.agentRunStartedAt ?? 0 });
  });
  return active.sort((left: ActiveSessionCandidate, right: ActiveSessionCandidate) =>
    right.priority - left.priority || right.startedAt - left.startedAt || left.index - right.index)
    .map((candidate: ActiveSessionCandidate): ProjectNavigationRow => {
      const task = candidate.task;
      const project = projects.find((item: ProjectProfile) => item.id === task.projectId);
      const host = hosts.find((item: HostProfile) => item.id === task.hostId);
      return { id: 'active-task-' + task.id, kind: 'active-task', task, project,
        group: host ? { id: host.id, host, projects: project ? [project] : [] } : undefined };
    });
}

/** Shortcuts and the machine tree share one list, with independent disclosure state. */
export function sidebarNavigationRows(hosts: HostProfile[], projects: ProjectProfile[], tasks: TaskSession[],
  navigation: ProjectNavigationState, activities: SessionActivityEntry[] = []): ProjectNavigationRow[] {
  const active = activeSessionRows(hosts, projects, tasks, activities);
  const rows: ProjectNavigationRow[] = [];
  if (active.length > 0) {
    rows.push({ id: 'active-sessions', kind: 'active', count: active.length });
    if (!navigation.activeCollapsed) rows.push(...active);
    rows.push({ id: 'separator-recent', kind: 'separator' });
  }
  const recent = recentSessionRows(hosts, projects, tasks, navigation.recentTaskIds ?? []);
  rows.push({ id: 'recent-sessions', kind: 'recent', count: recent.length });
  if (!navigation.recentCollapsed) {
    if (recent.length > 0) rows.push(...recent);
    else rows.push({ id: 'recent-empty', kind: 'recent-empty' });
  }
  const pinned = pinnedSessionRows(hosts, projects, tasks);
  rows.push({ id: 'separator-pinned', kind: 'separator' }, { id: 'pinned-sessions', kind: 'pinned', count: pinned.length });
  if (!navigation.pinnedCollapsed) {
    if (pinned.length > 0) rows.push(...pinned);
    else rows.push({ id: 'pinned-empty', kind: 'pinned-empty' });
  }
  const tree = projectNavigationRows(projectHostGroups(hosts, projects, tasks, false), tasks, navigation, false, false);
  rows.push({ id: 'separator-remote', kind: 'separator' }, { id: 'remote-machines', kind: 'remote' });
  if (!navigation.remoteCollapsed) rows.push(...tree.filter((row: ProjectNavigationRow) => row.kind !== 'global' && row.task?.scope !== 'global'));
  rows.push({ id: 'separator-global', kind: 'separator' }, { id: 'global-sessions', kind: 'global' });
  if (!navigation.globalCollapsed) rows.push(...tree.filter((row: ProjectNavigationRow) => row.task?.scope === 'global'));
  // Completed work can fall outside the eight recent entries. Collapsed parents still lead to its unread reply.
  const unread = tasks.filter((task: TaskSession) => !!task.unreadReplyId && shortcutVisible(task, projects));
  rows.forEach((row: ProjectNavigationRow) => {
    let count = 0;
    if (row.kind === 'remote' && navigation.remoteCollapsed) count = unread.filter((task: TaskSession) => task.scope !== 'global').length;
    else if (row.kind === 'global' && navigation.globalCollapsed) count = unread.filter((task: TaskSession) => task.scope === 'global').length;
    else if (row.kind === 'host' && navigation.collapsedHostIds.includes(row.group!.id)) {
      count = unread.filter((task: TaskSession) => task.hostId === row.group!.id).length;
    } else if (row.kind === 'project' && navigation.collapsedProjectIds.includes(row.project!.id)) {
      count = unread.filter((task: TaskSession) => task.projectId === row.project!.id).length;
    }
    if (count > 0) row.unreadCount = count;
  });
  return rows;
}

export function projectHostId(project: ProjectProfile): string {
  return project.locations[0]?.hostId ?? '';
}

/** Connection identity, not its display name, determines the group. */
export function projectHostGroups(hosts: HostProfile[], projects: ProjectProfile[], tasks: TaskSession[], archived: boolean): ProjectHostGroup[] {
  const visible = projects.filter((project: ProjectProfile) => (archived ?
    (project.archived === true || tasks.some((task: TaskSession) => task.projectId === project.id && task.archived === true)) : !project.archived));
  const groups: ProjectHostGroup[] = [];
  hosts.forEach((host: HostProfile) => {
    const children = visible.filter((project: ProjectProfile) => projectHostId(project) === host.id);
    // Empty live machines provide a direct entry to their first directory. Removed machines keep history only.
    if (children.length > 0 || (!archived && !host.removed)) groups.push({ id: host.id, host, projects: children });
  });
  return groups;
}

export function projectNavigationRows(groups: ProjectHostGroup[], tasks: TaskSession[], navigation: ProjectNavigationState,
  archived: boolean, manage: boolean): ProjectNavigationRow[] {
  const rows: ProjectNavigationRow[] = [];
  groups.forEach((group: ProjectHostGroup) => {
    rows.push({ id: 'host-' + group.id, kind: 'host', group });
    if (navigation.collapsedHostIds.includes(group.id)) return;
    if (manage && group.projects.length === 0) rows.push({ id: 'empty-host-' + group.id, kind: 'empty', group });
    group.projects.forEach((project: ProjectProfile) => {
      rows.push({ id: 'project-' + project.id, kind: 'project', group, project });
      if (!manage && navigation.collapsedProjectIds.includes(project.id)) return;
      const children = tasks.filter((task: TaskSession) => task.projectId === project.id &&
        (archived || manage || !isTaskDraft(task)) &&
        (archived ? (project.archived === true || task.archived === true) : !task.archived));
      if (manage && !archived && children.length === 0) rows.push({ id: 'empty-project-' + project.id, kind: 'empty', group, project });
      (archived || manage ? children : sentSessionOrder(children))
        .forEach((task: TaskSession) => rows.push({ id: 'task-' + task.id, kind: 'task', group, project, task }));
    });
  });
  // Global sessions are independent of project groups and always follow them.
  const globalTasks = tasks.filter((task: TaskSession) => task.scope === 'global' &&
    (archived ? task.archived === true : !task.archived) && (archived || manage || !isTaskDraft(task)));
  if (!archived || globalTasks.length > 0) rows.push({ id: 'global-sessions', kind: 'global' });
  (archived || manage ? globalTasks : sentSessionOrder(globalTasks))
    .forEach((task: TaskSession) => rows.push({ id: 'task-' + task.id, kind: 'task', task }));
  return rows;
}

export function cleanProjectNavigation(value: ProjectNavigationState, hosts: HostProfile[], projects: ProjectProfile[]): ProjectNavigationState {
  return {
    collapsedHostIds: value.collapsedHostIds.filter((id: string, index: number) => value.collapsedHostIds.indexOf(id) === index &&
      hosts.some((host: HostProfile) => host.id === id)),
    collapsedProjectIds: value.collapsedProjectIds.filter((id: string, index: number) => value.collapsedProjectIds.indexOf(id) === index &&
      projects.some((project: ProjectProfile) => project.id === id)),
    pinnedCollapsed: value.pinnedCollapsed, remoteCollapsed: value.remoteCollapsed, globalCollapsed: value.globalCollapsed,
    recentCollapsed: value.recentCollapsed, activeCollapsed: value.activeCollapsed,
    recentTaskIds: value.recentTaskIds?.filter((id: string, index: number) => value.recentTaskIds!.indexOf(id) === index).slice(0, MAX_RECENT_SESSIONS)
  };
}

export function revealProjectNavigation(value: ProjectNavigationState, project: ProjectProfile): ProjectNavigationState {
  return { collapsedHostIds: value.collapsedHostIds.filter((id: string) => id !== projectHostId(project)),
    collapsedProjectIds: value.collapsedProjectIds.filter((id: string) => id !== project.id), pinnedCollapsed: value.pinnedCollapsed,
    remoteCollapsed: false, globalCollapsed: value.globalCollapsed, recentCollapsed: value.recentCollapsed, activeCollapsed: value.activeCollapsed,
    recentTaskIds: value.recentTaskIds?.slice() };
}

export function restoreProjectNavigation(value: ProjectNavigationState | undefined, hosts: HostProfile[], projects: ProjectProfile[],
  selected: TaskSession | undefined): ProjectNavigationState {
  const groups = projectHostGroups(hosts, projects, [], false);
  const current = projects.find((project: ProjectProfile) => project.id === selected?.projectId && !project.archived);
  const initial = value ?? { collapsedHostIds: groups.filter((group: ProjectHostGroup) => group.id !== (current ? projectHostId(current) : groups[0]?.id))
      .map((group: ProjectHostGroup) => group.id),
    collapsedProjectIds: projects.filter((project: ProjectProfile) => project.id !== (current?.id ?? groups[0]?.projects[0]?.id))
      .map((project: ProjectProfile) => project.id) };
  const clean = cleanProjectNavigation(initial, hosts, projects);
  const restored = current ? revealProjectNavigation(clean, current) : clean;
  restored.remoteCollapsed = clean.remoteCollapsed;
  return restored;
}

export function toggleNavigationId(ids: string[], id: string): string[] {
  return ids.includes(id) ? ids.filter((item: string) => item !== id) : ids.concat([id]);
}
