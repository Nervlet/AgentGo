import { PersistedWorkbench, ProjectProfile, ProjectLocation, ProjectWorkspace, TaskSession, ToolSession } from '../workspace/WorkbenchModels';
import { HostProfile } from './HostProfile';

export interface HostRemovalImpact {
  projectNames: string[];
  locationCount: number;
  taskCount: number;
  terminalIds: string[];
}

export function hostRemovalImpact(state: PersistedWorkbench, hostId: string): HostRemovalImpact {
  const affected = state.projects.filter((project: ProjectProfile) =>
    project.locations.some((location: ProjectLocation) => location.hostId === hostId));
  const terminalIds: string[] = [];
  state.workspaces.filter((workspace: ProjectWorkspace) => workspace.hostId === hostId).forEach((workspace: ProjectWorkspace) => {
    workspace.tabs.forEach((tab: ToolSession) => { if (tab.kind === 'terminal') terminalIds.push(tab.id); });
  });
  return { projectNames: affected.map((project: ProjectProfile) => project.name),
    locationCount: affected.reduce((count: number, project: ProjectProfile) =>
      count + project.locations.filter((location: ProjectLocation) => location.hostId === hostId).length, 0),
    taskCount: state.tasks.filter((task: TaskSession) => task.scope !== 'global' && task.hostId === hostId).length, terminalIds };
}

/** Remove the connection and its phone records without touching the remote host. */
export function removeSavedHost(state: PersistedWorkbench, hostId: string): PersistedWorkbench {
  if (!hostId || (!state.hosts.some((host: HostProfile) => host.id === hostId) &&
    !state.projects.some((project: ProjectProfile) => project.locations.some((location: ProjectLocation) => location.hostId === hostId)) &&
    !state.tasks.some((task: TaskSession) => task.scope !== 'global' && task.hostId === hostId) &&
    !state.workspaces.some((workspace: ProjectWorkspace) => workspace.hostId === hostId))) return state;
  const projects = state.projects.filter((project: ProjectProfile) =>
    !project.locations.some((location: ProjectLocation) => location.hostId === hostId) ||
    project.locations.some((location: ProjectLocation) => location.hostId !== hostId)).map((project: ProjectProfile): ProjectProfile => {
    if (!project.locations.some((location: ProjectLocation) => location.hostId === hostId)) return project;
    const locations = project.locations.filter((location: ProjectLocation) => location.hostId !== hostId);
    const active = locations.filter((location: ProjectLocation) => location.retired !== true);
    return { id: project.id, name: project.name, locations,
      defaultLocationId: active.some((location: ProjectLocation) => location.id === project.defaultLocationId) ?
        project.defaultLocationId : (active[0]?.id ?? '') };
  });
  const hosts = state.hosts.filter((host: HostProfile) => host.id !== hostId);
  const tasks = state.tasks.filter((task: TaskSession) => task.scope === 'global' || task.hostId !== hostId);
  const visible = (task: TaskSession): boolean => task.archived !== true && (task.scope === 'global' ||
    projects.some((project: ProjectProfile) => project.id === task.projectId));
  const current = tasks.find((task: TaskSession) => task.id === state.selectedTaskId);
  const navigation = state.projectNavigation;
  return { version: state.version, hosts, projects, tasks,
    workspaces: state.workspaces.filter((workspace: ProjectWorkspace) => workspace.hostId !== hostId),
    selectedTaskId: current && visible(current) ? current.id : (tasks.find(visible)?.id ?? ''),
    setupDraft: state.setupDraft?.hostId === hostId ? undefined : state.setupDraft,
    projectNavigation: navigation ? { pinnedCollapsed: navigation.pinnedCollapsed, remoteCollapsed: navigation.remoteCollapsed,
      globalCollapsed: navigation.globalCollapsed, recentCollapsed: navigation.recentCollapsed,
      collapsedHostIds: navigation.collapsedHostIds.filter((id: string) => id !== hostId),
      collapsedProjectIds: navigation.collapsedProjectIds.filter((id: string) => projects.some((project: ProjectProfile) => project.id === id)),
      recentTaskIds: navigation.recentTaskIds?.filter((id: string) => tasks.some((task: TaskSession) => task.id === id)) } : undefined };
}
