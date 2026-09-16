import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession, ProjectNavigationState, isTaskDraft } from '../../../core/workspace/WorkbenchModels';

export type ProjectListMode = 'projects' | 'manage' | 'archives';

export interface ProjectHostGroup {
  id: string;
  host: HostProfile;
  projects: ProjectProfile[];
}

export interface ProjectNavigationRow {
  id: string;
  kind: 'host' | 'project' | 'task' | 'empty' | 'global';
  group?: ProjectHostGroup;
  project?: ProjectProfile;
  task?: TaskSession;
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
      children.forEach((task: TaskSession) => rows.push({ id: 'task-' + task.id, kind: 'task', group, project, task }));
    });
  });
  // Global sessions are independent of the machine tree and always follow it.
  const globalTasks = tasks.filter((task: TaskSession) => task.scope === 'global' &&
    (archived ? task.archived === true : !task.archived) && (archived || manage || !isTaskDraft(task)));
  if (!archived || globalTasks.length > 0) rows.push({ id: 'global-sessions', kind: 'global' });
  globalTasks.forEach((task: TaskSession) => rows.push({ id: 'task-' + task.id, kind: 'task', task }));
  return rows;
}

export function cleanProjectNavigation(value: ProjectNavigationState, hosts: HostProfile[], projects: ProjectProfile[]): ProjectNavigationState {
  return {
    collapsedHostIds: value.collapsedHostIds.filter((id: string, index: number) => value.collapsedHostIds.indexOf(id) === index &&
      hosts.some((host: HostProfile) => host.id === id)),
    collapsedProjectIds: value.collapsedProjectIds.filter((id: string, index: number) => value.collapsedProjectIds.indexOf(id) === index &&
      projects.some((project: ProjectProfile) => project.id === id))
  };
}

export function revealProjectNavigation(value: ProjectNavigationState, project: ProjectProfile): ProjectNavigationState {
  return { collapsedHostIds: value.collapsedHostIds.filter((id: string) => id !== projectHostId(project)),
    collapsedProjectIds: value.collapsedProjectIds.filter((id: string) => id !== project.id) };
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
  return current ? revealProjectNavigation(clean, current) : clean;
}

export function toggleNavigationId(ids: string[], id: string): string[] {
  return ids.includes(id) ? ids.filter((item: string) => item !== id) : ids.concat([id]);
}
