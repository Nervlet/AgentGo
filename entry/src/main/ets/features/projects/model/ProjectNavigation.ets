import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession, ProjectNavigationState, isTaskDraft, MAX_RECENT_SESSIONS, shortcutTaskVisible, pinnedTaskSessions, recentTaskSessions } from '../../../core/workspace/WorkbenchModels';

export type ProjectSessionShortcut = '' | 'pinned' | 'recent';

export interface ProjectHostGroup {
  id: string;
  host: HostProfile;
  projects: ProjectProfile[];
}

export interface ProjectNavigationRow {
  id: string;
  kind: 'host' | 'project' | 'task' | 'empty' | 'global' | 'pinned' | 'pinned-task' | 'pinned-empty' | 'remote' | 'separator' |
    'recent' | 'recent-task' | 'recent-empty' | 'local-environments' | 'day';
  day?: string;
  collapsed?: boolean;
  count?: number;
  unreadCount?: number;
  group?: ProjectHostGroup;
  project?: ProjectProfile;
  task?: TaskSession;
}

/** Explicit user visits/sends change MRU order; background stream events do not. */
export function rememberRecentSession(ids: string[], taskId: string, projects: ProjectProfile[], tasks: TaskSession[]): string[] {
  const task = tasks.find((item: TaskSession) => item.id === taskId);
  if (!task || !shortcutTaskVisible(task, projects)) return ids;
  const next = [taskId].concat(ids.filter((id: string, index: number) => id !== taskId && ids.indexOf(id) === index &&
    tasks.some((item: TaskSession) => item.id === id && shortcutTaskVisible(item, projects)))).slice(0, MAX_RECENT_SESSIONS);
  return next.length === ids.length && next.every((id: string, index: number) => id === ids[index]) ? ids : next;
}

export function recentSessionRows(hosts: HostProfile[], projects: ProjectProfile[], tasks: TaskSession[],
  ids: string[]): ProjectNavigationRow[] {
  const rows: ProjectNavigationRow[] = [];
  recentTaskSessions(projects, tasks, ids).forEach((task: TaskSession) => {
    const project = projects.find((item: ProjectProfile) => item.id === task.projectId);
    const host = hosts.find((item: HostProfile) => item.id === task.hostId);
    rows.push({ id: 'recent-task-' + task.id, kind: 'recent-task', task, project,
      group: host ? { id: host.id, host, projects: project ? [project] : [] } : undefined });
  });
  return rows;
}

/** Pinned conversations remain independent of the tree's expanded/collapsed state. */
export function pinnedSessionRows(hosts: HostProfile[], projects: ProjectProfile[], tasks: TaskSession[]): ProjectNavigationRow[] {
  return pinnedTaskSessions(projects, tasks)
    .map((task: TaskSession): ProjectNavigationRow => {
      const project = projects.find((item: ProjectProfile) => item.id === task.projectId);
      const host = hosts.find((item: HostProfile) => item.id === task.hostId);
      return { id: 'pinned-task-' + task.id, kind: 'pinned-task', task, project,
        group: host ? { id: host.id, host, projects: project ? [project] : [] } : undefined };
    });
}

/** Sort a view, never the owning array: pins and equal-order sessions retain their established order. */
export function sentSessionOrder(tasks: TaskSession[]): TaskSession[] {
  const positions = new Map<string, number>();
  tasks.forEach((task: TaskSession, index: number) => positions.set(task.id, index));
  return tasks.slice().sort((left: TaskSession, right: TaskSession) =>
    (right.lastSentOrder ?? 0) - (left.lastSentOrder ?? 0) || positions.get(left.id)! - positions.get(right.id)!);
}

/** Keep host identity visible once per group, including when project names repeat across hosts. */
export function matchingScopeGroups(hosts: HostProfile[], projects: ProjectProfile[], query: string): ProjectHostGroup[] {
  const terms = query.toLocaleLowerCase().trim().split(/\s+/).filter((word: string) => !!word);
  const matches = (name: string): boolean => terms.every((word: string) => name.toLocaleLowerCase().includes(word));
  const groups = projectHostGroups(hosts, projects, [], false);
  if (!terms.length) return groups;
  const result: ProjectHostGroup[] = [];
  groups.forEach((group: ProjectHostGroup) => {
    const children = group.projects.filter((project: ProjectProfile) => matches(group.host.name + ' ' + project.name));
    if (children.length || matches(group.host.name)) result.push({ id: group.id, host: group.host, projects: children });
  });
  return result;
}

export function inSessionScope(task: TaskSession, scope: string): boolean {
  if (!scope || scope === 'tree') return true;
  if (scope === 'local') return task.scope === 'global';
  return task.scope !== 'global' && (scope === 'host:' + task.hostId || scope === 'project:' + task.projectId);
}

/** A session has one row. MRU tracks explicit visits, never stream updates. */
export function sessionInboxRows(hosts: HostProfile[], projects: ProjectProfile[], tasks: TaskSession[],
  navigation: ProjectNavigationState, scope: string, selectedId: string, collapsedDays: string[] = [], now: Date = new Date()): ProjectNavigationRow[] {
  const projectById = new Map<string, ProjectProfile>();
  const groups = new Map<string, ProjectHostGroup>();
  projects.forEach((project: ProjectProfile) => projectById.set(project.id, project));
  hosts.forEach((host: HostProfile) => groups.set(host.id, { id: host.id, host, projects: [] }));
  const visible = tasks.filter((task: TaskSession) => !task.archived && inSessionScope(task, scope) &&
    (task.scope === 'global' || projectById.has(task.projectId)) &&
    (!isTaskDraft(task) || task.id === selectedId || !!task.draft.trim() || !!task.attachments?.length));
  const pins = visible.filter((task: TaskSession) => !!task.pinned);
  const recent = navigation.recentTaskIds ?? [];
  const active = sentSessionOrder(visible.filter((task: TaskSession) => !task.pinned));
  const rank = (task: TaskSession): number => {
    if (task.id === selectedId && isTaskDraft(task)) return -1;
    const index = recent.indexOf(task.id);
    return index < 0 ? recent.length : index;
  };
  active.sort((a: TaskSession, b: TaskSession) => rank(a) - rank(b));
  const rows: ProjectNavigationRow[] = [];
  const section = (items: TaskSession[], pinned: boolean, collapsed: boolean, day: string = ''): void => {
    if (!items.length) return;
    const prefix = pinned ? 'pinned' : 'recent';
    rows.push({ id: day ? 'day-' + day : prefix + '-sessions', kind: day ? 'day' : pinned ? 'pinned' : 'recent',
      day, collapsed, count: items.length,
      unreadCount: collapsed ? items.filter((item: TaskSession) => !!item.unreadReplyId).length : 0 });
    if (collapsed) return;
    items.forEach((task: TaskSession) => {
      rows.push({ id: prefix + '-task-' + task.id, kind: pinned ? 'pinned-task' : 'recent-task', task,
        project: projectById.get(task.projectId), group: groups.get(task.hostId) });
    });
  };
  section(pins, true, !!navigation.pinnedCollapsed);
  if (navigation.recentCollapsed) {
    section(active, false, true);
  } else {
    const today = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
    const yesterday = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1).getTime();
    const bucket = (task: TaskSession): string => {
      const time = task.lastMessageAt ?? task.agentRunStartedAt ?? 0;
      if (!time && (isTaskDraft(task) || !!task.draft)) return 'today';
      return time >= today ? 'today' : time >= yesterday ? 'yesterday' : 'older';
    };
    ['today', 'yesterday', 'older'].forEach((day: string) => {
      section(active.filter((task: TaskSession) => bucket(task) === day), false, collapsedDays.includes(day), day);
    });
  }
  return rows;
}

/** Shortcuts and the machine tree share one list, with independent disclosure state. */
export function sidebarNavigationRows(hosts: HostProfile[], projects: ProjectProfile[], tasks: TaskSession[],
  navigation: ProjectNavigationState): ProjectNavigationRow[] {
  const pinned = pinnedSessionRows(hosts, projects, tasks);
  const rows: ProjectNavigationRow[] = [{ id: 'pinned-sessions', kind: 'pinned', count: pinned.length }];
  if (!navigation.pinnedCollapsed) {
    if (pinned.length > 0) rows.push(...pinned);
    else rows.push({ id: 'pinned-empty', kind: 'pinned-empty' });
  }
  const recent = recentSessionRows(hosts, projects, tasks, navigation.recentTaskIds ?? []);
  rows.push({ id: 'separator-recent', kind: 'separator' }, { id: 'recent-sessions', kind: 'recent', count: recent.length });
  if (!navigation.recentCollapsed) {
    if (recent.length > 0) rows.push(...recent);
    else rows.push({ id: 'recent-empty', kind: 'recent-empty' });
  }
  const tree = projectNavigationRows(projectHostGroups(hosts, projects, tasks, false), tasks, navigation, false, false);
  rows.push({ id: 'separator-remote', kind: 'separator' }, { id: 'remote-machines', kind: 'remote' });
  if (!navigation.remoteCollapsed) rows.push(...tree.filter((row: ProjectNavigationRow) =>
    row.kind !== 'global' && row.task?.scope !== 'global' && !row.group?.host.localEnvironment));
  const local = tree.filter((row: ProjectNavigationRow) => !!row.group?.host.localEnvironment);
  if (local.length) rows.push({ id: 'separator-local', kind: 'separator' }, { id: 'local-environments', kind: 'local-environments' }, ...local);
  rows.push({ id: 'separator-global', kind: 'separator' }, { id: 'global-sessions', kind: 'global' });
  if (!navigation.globalCollapsed) rows.push(...tree.filter((row: ProjectNavigationRow) => row.task?.scope === 'global'));
  // Completed work can fall outside the eight recent entries. Collapsed parents still lead to its unread reply.
  const unread = tasks.filter((task: TaskSession) => !!task.unreadReplyId && shortcutTaskVisible(task, projects));
  rows.forEach((row: ProjectNavigationRow) => {
    let count = 0;
    if (row.kind === 'remote' && navigation.remoteCollapsed) count = unread.filter((task: TaskSession) =>
      task.scope !== 'global' && !hosts.some((host: HostProfile) => host.id === task.hostId && !!host.localEnvironment)).length;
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
  const visible = projects.filter((project: ProjectProfile) => !archived ||
    tasks.some((task: TaskSession) => task.projectId === project.id && task.archived === true));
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
      const children = tasks.filter((task: TaskSession) => task.projectId === project.id &&
        (archived || manage || !isTaskDraft(task)) &&
        (archived ? task.archived === true : !task.archived));
      if (!manage && children.length === 0) return;
      rows.push({ id: 'project-' + project.id, kind: 'project', group, project });
      if (!manage && navigation.collapsedProjectIds.includes(project.id)) return;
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
    recentCollapsed: value.recentCollapsed,
    recentTaskIds: value.recentTaskIds?.filter((id: string, index: number) => value.recentTaskIds!.indexOf(id) === index).slice(0, MAX_RECENT_SESSIONS)
  };
}

export function revealProjectNavigation(value: ProjectNavigationState, project: ProjectProfile): ProjectNavigationState {
  return { collapsedHostIds: value.collapsedHostIds.filter((id: string) => id !== projectHostId(project)),
    collapsedProjectIds: value.collapsedProjectIds.filter((id: string) => id !== project.id), pinnedCollapsed: value.pinnedCollapsed,
    remoteCollapsed: false, globalCollapsed: value.globalCollapsed, recentCollapsed: value.recentCollapsed,
    recentTaskIds: value.recentTaskIds?.slice() };
}

export function restoreProjectNavigation(value: ProjectNavigationState | undefined, hosts: HostProfile[], projects: ProjectProfile[],
  selected: TaskSession | undefined): ProjectNavigationState {
  const groups = projectHostGroups(hosts, projects, [], false);
  const current = projects.find((project: ProjectProfile) => project.id === selected?.projectId);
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
