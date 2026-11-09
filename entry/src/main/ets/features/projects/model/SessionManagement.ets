import { HostProfile } from '../../../core/ssh/HostProfile';
import { PersistedWorkbench, ProjectProfile, TaskSession, isGlobalTask } from '../../../core/workspace/WorkbenchModels';
import { projectArchiveTargets } from '../../../core/workspace/WorkbenchManagement';

/** What the management dialog edits: a session (`task`) or a project. */
export interface ManagedTarget { kind: string; id: string; }

export function managedTask(state: PersistedWorkbench, target: ManagedTarget): TaskSession | undefined {
  return state.tasks.find((task: TaskSession) => task.id === target.id);
}
export function managedProject(state: PersistedWorkbench, target: ManagedTarget): ProjectProfile | undefined {
  return state.projects.find((project: ProjectProfile) => project.id === target.id);
}
export function managedDirectory(state: PersistedWorkbench, target: ManagedTarget): string {
  return target.kind === 'project' ? managedProject(state, target)?.locations[0]?.directory ?? '' : managedTask(state, target)?.directory ?? '';
}
export function managedHostId(state: PersistedWorkbench, target: ManagedTarget): string | undefined {
  return target.kind === 'project' ? managedProject(state, target)?.locations[0]?.hostId : managedTask(state, target)?.hostId;
}
export function managedHost(state: PersistedWorkbench, target: ManagedTarget): HostProfile | undefined {
  const hostId = managedHostId(state, target);
  return state.hosts.find((host: HostProfile) => host.id === hostId);
}
export function managedArchived(state: PersistedWorkbench, target: ManagedTarget): boolean {
  return target.kind !== 'project' && managedTask(state, target)?.archived === true;
}
/** Sessions an archive (`archived`) or restore/delete (`!archived`) action applies to. */
export function managedArchiveTargets(state: PersistedWorkbench, target: ManagedTarget, archived: boolean): TaskSession[] {
  return target.kind === 'project' ? projectArchiveTargets(state, target.id, archived) :
    state.tasks.filter((task: TaskSession) => task.id === target.id && (archived ? !task.archived : task.archived === true));
}
/** The session's machine was removed, so only the phone's copy remains. */
export function managedLocalOnly(state: PersistedWorkbench, target: ManagedTarget): boolean {
  const hostId = managedHostId(state, target);
  return !isGlobalTask(managedTask(state, target)) && !state.hosts.some((host: HostProfile) => host.id === hostId && !host.removed);
}
/** Deleting these sessions leaves the project without any session. */
export function managedLastRecords(state: PersistedWorkbench, target: ManagedTarget): boolean {
  const projectId = target.kind === 'project' ? target.id : managedTask(state, target)?.projectId;
  const ids = managedArchiveTargets(state, target, false).map((task: TaskSession) => task.id);
  return !!projectId && ids.length > 0 && !state.tasks.some((task: TaskSession) => task.projectId === projectId && !ids.includes(task.id));
}
