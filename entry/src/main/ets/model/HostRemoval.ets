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
    project.locations.some((location: ProjectLocation) => location.hostId === hostId && location.retired !== true));
  const terminalIds: string[] = [];
  state.workspaces.filter((workspace: ProjectWorkspace) => workspace.hostId === hostId).forEach((workspace: ProjectWorkspace) => {
    workspace.tabs.forEach((tab: ToolSession) => { if (tab.kind === 'terminal') terminalIds.push(tab.id); });
  });
  return { projectNames: affected.map((project: ProjectProfile) => project.name),
    locationCount: affected.reduce((count: number, project: ProjectProfile) =>
      count + project.locations.filter((location: ProjectLocation) => location.hostId === hostId && location.retired !== true).length, 0),
    taskCount: state.tasks.filter((task: TaskSession) => task.hostId === hostId).length, terminalIds };
}

/** Remove the reusable connection, retaining identities and content needed to read history. */
export function removeSavedHost(state: PersistedWorkbench, hostId: string): PersistedWorkbench {
  if (!state.hosts.some((host: HostProfile) => host.id === hostId && host.removed !== true)) return state;
  const projects = state.projects.map((project: ProjectProfile): ProjectProfile => {
    if (!project.locations.some((location: ProjectLocation) => location.hostId === hostId && location.retired !== true)) return project;
    const locations = project.locations.map((location: ProjectLocation): ProjectLocation => location.hostId === hostId ?
      { id: location.id, hostId: location.hostId, directory: location.directory, label: location.label, retired: true } : location);
    const active = locations.filter((location: ProjectLocation) => location.retired !== true);
    return { id: project.id, name: project.name, isDemo: project.isDemo, archived: project.archived, locations,
      defaultLocationId: active.some((location: ProjectLocation) => location.id === project.defaultLocationId) ?
        project.defaultLocationId : (active[0]?.id ?? '') };
  });
  const hosts = state.hosts.map((host: HostProfile): HostProfile => host.id === hostId ?
    { id: host.id, name: host.name, hostname: host.hostname, username: host.username, port: host.port,
      authentication: host.authentication, isDemo: host.isDemo, removed: true } : host);
  return { version: state.version, hosts, projects, tasks: state.tasks.slice(),
    workspaces: state.workspaces.slice(), selectedTaskId: state.selectedTaskId,
    setupDraft: state.setupDraft?.hostId === hostId ? undefined : state.setupDraft, projectNavigation: state.projectNavigation };
}
