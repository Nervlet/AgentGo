import { localized } from '../../../shared/i18n/Localization';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession, taskDisplayTitle } from '../../../core/workspace/WorkbenchModels';
import { windowSupportsSplit } from '../../../shared/model/WindowLayout';
export interface ArchiveLocation { key: string; hostId: string; projectId: string; name: string; directory: string; tasks: TaskSession[]; }
export interface ArchiveMachine { id: string; name: string; removed: boolean; locations: ArchiveLocation[]; }
export function isArchivedSession(task: TaskSession, _projects: ProjectProfile[] = []): boolean { return task.archived === true; }
export function archiveLocationKey(hostId: string, projectId: string, directory: string): string { return JSON.stringify([hostId, projectId, directory]); }
/** Machine and project rows exist only while they contain an archived session. */
export function archiveTree(hosts: HostProfile[], projects: ProjectProfile[], tasks: TaskSession[]): ArchiveMachine[] {
  const machines: ArchiveMachine[] = [];
  tasks.filter((task: TaskSession) => task.scope !== 'global' && task.archived === true).forEach((task: TaskSession) => {
    let machine = machines.find((item: ArchiveMachine) => item.id === task.hostId);
    if (!machine) {
      const host = hosts.find((item: HostProfile) => item.id === task.hostId);
      machine = { id: task.hostId, name: host?.name ?? localized($r('app.string.chat_removed_host')), removed: !host || host.removed === true, locations: [] };
      machines.push(machine);
    }
    const key = archiveLocationKey(task.hostId, task.projectId, task.directory);
    let location = machine.locations.find((item: ArchiveLocation) => item.key === key);
    if (!location) {
      const project = projects.find((item: ProjectProfile) => item.id === task.projectId);
      location = { key, hostId: task.hostId, projectId: task.projectId, name: project?.name ?? task.project, directory: task.directory, tasks: [] };
      machine.locations.push(location);
    }
    location.tasks.push(task);
  });
  return machines.sort((a: ArchiveMachine, b: ArchiveMachine) => hosts.findIndex(h => h.id === a.id) - hosts.findIndex(h => h.id === b.id));
}
export function reconcileArchiveSelection(key: string, machines: ArchiveMachine[], globalTasks: TaskSession[], split: boolean): string {
  const keys = machines.flatMap((machine: ArchiveMachine) => machine.locations.map((location: ArchiveLocation) => location.key));
  if (globalTasks.length) keys.push('global');
  if (keys.includes(key)) return key;
  return split ? (keys[0] ?? '') : '';
}
export function archiveMatches(task: TaskSession, query: string, context: string = ''): boolean {
  return (taskDisplayTitle(task) + ' ' + task.project + ' ' + task.directory + ' ' + context).toLowerCase().includes(query.trim().toLowerCase());
}
export function archiveUseSplit(width: number): boolean { return windowSupportsSplit(width); }
export function archiveNavigationWidth(width: number): number { return Math.max(196, Math.min(252, width * 0.28)); }
