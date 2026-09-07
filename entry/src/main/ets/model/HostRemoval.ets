import { PersistedWorkbench, ProjectProfile, ProjectLocation, ProjectWorkspace, TaskSession, ToolSession } from './WorkbenchModels';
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
    taskCount: state.tasks.filter((task: TaskSession) => task.hostId === hostId).length, terminalIds };
}

/** Only call after explicitly confirming the affected local sessions and locations. */
export function removeSavedHost(state: PersistedWorkbench, hostId: string): PersistedWorkbench {
  if (!state.hosts.some((host: HostProfile) => host.id === hostId)) return state;
  const projects = state.projects.map((project: ProjectProfile): ProjectProfile => {
    const locations = project.locations.filter((location: ProjectLocation) => location.hostId !== hostId);
    if (locations.length === project.locations.length) return project;
    return { id: project.id, name: project.name, isDemo: project.isDemo, locations,
      defaultLocationId: locations.some((location: ProjectLocation) => location.id === project.defaultLocationId) ?
        project.defaultLocationId : (locations[0]?.id ?? '') };
  });
  const tasks = state.tasks.filter((task: TaskSession) => task.hostId !== hostId);
  return { version: state.version, hosts: state.hosts.filter((host: HostProfile) => host.id !== hostId), projects, tasks,
    workspaces: state.workspaces.filter((workspace: ProjectWorkspace) => workspace.hostId !== hostId),
    selectedTaskId: tasks.some((task: TaskSession) => task.id === state.selectedTaskId) ? state.selectedTaskId : (tasks[0]?.id ?? ''),
    setupDraft: state.setupDraft?.hostId === hostId ? undefined : state.setupDraft };
}
