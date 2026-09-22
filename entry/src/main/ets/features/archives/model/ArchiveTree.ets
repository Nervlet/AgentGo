import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession } from '../../../core/workspace/WorkbenchModels';
export interface ArchiveLocation { key: string; hostId: string; projectId: string; name: string; directory: string; projectArchived: boolean; tasks: TaskSession[]; }
export interface ArchiveMachine { id: string; name: string; removed: boolean; locations: ArchiveLocation[]; }
export function isArchivedSession(task: TaskSession, projects: ProjectProfile[]): boolean {
  return task.archived === true || (task.scope !== 'global' && projects.some((p: ProjectProfile) => p.id === task.projectId && p.archived));
}
export function archiveLocationKey(hostId: string, projectId: string, directory: string): string { return JSON.stringify([hostId, projectId, directory]); }
export function archiveTree(hosts: HostProfile[], projects: ProjectProfile[], tasks: TaskSession[]): ArchiveMachine[] {
  const machines: ArchiveMachine[] = [];
  const add = (hostId: string, projectId: string, name: string, directory: string, archived: boolean): ArchiveLocation => {
    let machine = machines.find((h: ArchiveMachine) => h.id === hostId);
    if (!machine) { const host = hosts.find((h: HostProfile) => h.id === hostId);
      machine = {id: hostId, name: host?.name ?? '已移除的机器', removed: !host || host.removed === true, locations: []}; machines.push(machine); }
    const key = archiveLocationKey(hostId, projectId, directory);
    let location = machine.locations.find((p: ArchiveLocation) => p.key === key);
    if (!location) { location = {key, hostId, projectId, name, directory, projectArchived: archived, tasks: []}; machine.locations.push(location); }
    return location;
  };
  projects.filter((p: ProjectProfile) => p.archived).forEach((p: ProjectProfile) => {
    p.locations.forEach(l => { add(l.hostId, p.id, p.name, l.directory, true); });
  });
  tasks.filter((t: TaskSession) => t.scope !== 'global' && isArchivedSession(t, projects)).forEach((task: TaskSession) => {
    const project = projects.find((p: ProjectProfile) => p.id === task.projectId);
    add(task.hostId, task.projectId, project?.name ?? task.project, task.directory, project?.archived === true).tasks.push(task);
  });
  return machines.sort((a: ArchiveMachine, b: ArchiveMachine) => hosts.findIndex(h => h.id === a.id) - hosts.findIndex(h => h.id === b.id));
}
export function archiveMatches(task: TaskSession, query: string, context: string = ''): boolean {
  return (task.title + ' ' + task.project + ' ' + task.directory + ' ' + context).toLowerCase().includes(query.trim().toLowerCase());
}
export function archiveUseSplit(width: number): boolean { return width >= 650; }
export function archiveNavigationWidth(width: number): number { return Math.max(196, Math.min(252, width * 0.28)); }
