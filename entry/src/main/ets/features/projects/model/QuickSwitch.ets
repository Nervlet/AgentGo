import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession, ToolKind, taskDisplayTitle } from '../../../core/workspace/WorkbenchModels';

export interface QuickSwitchItem {
  id: string;
  kind: 'local' | 'host' | 'project' | 'task' | 'global' | 'tool';
  tool?: ToolKind;
  label: string;
  detail: string;
  hostId: string;
  targetId: string;
}

/** Search presentation only; selecting a machine must not create a chat or connect to SSH. */
export function quickSwitchItems(hosts: HostProfile[], projects: ProjectProfile[], tasks: TaskSession[], recent: string[],
  query: string, hostFilter: string, localLabel: string, newGlobalLabel: string): QuickSwitchItem[] {
  const rows: QuickSwitchItem[] = [];
  const available = hosts.filter((host: HostProfile): boolean => !host.removed);
  if (!hostFilter) {
    rows.push({ id: 'local', kind: 'local', label: localLabel, detail: '', hostId: 'local', targetId: '' });
    available.forEach((host: HostProfile): void => {
      rows.push({ id: 'host-' + host.id, kind: 'host', label: host.name,
        detail: host.localEnvironment === 'hishell' ? '' : host.username + '@' + host.hostname, hostId: host.id, targetId: host.id });
    });
  }
  projects.forEach((project: ProjectProfile): void => {
    const location = project.locations[0];
    const host = available.find((item: HostProfile): boolean => item.id === location?.hostId);
    if (project.locations.length !== 1 || !host || (hostFilter && hostFilter !== host.id)) return;
    rows.push({ id: 'project-' + project.id, kind: 'project', label: project.name,
      detail: host.name + ' · ' + location.directory, hostId: host.id, targetId: project.id });
  });
  const sessions = tasks.filter((task: TaskSession): boolean => !task.archived && !task.forkDraft &&
    (task.scope === 'global' || projects.some((project: ProjectProfile): boolean => project.id === task.projectId)));
  sessions.sort((left: TaskSession, right: TaskSession): number => {
    const a = recent.indexOf(left.id);
    const b = recent.indexOf(right.id);
    if (a >= 0 || b >= 0) return (a < 0 ? recent.length : a) - (b < 0 ? recent.length : b);
    return (right.lastMessageAt ?? 0) - (left.lastMessageAt ?? 0);
  });
  const sessionRows: QuickSwitchItem[] = [];
  sessions.forEach((task: TaskSession): void => {
    const local = task.scope === 'global';
    const hostId = local ? 'local' : task.hostId;
    if (hostFilter && hostFilter !== hostId) return;
    const host = available.find((item: HostProfile): boolean => item.id === hostId);
    if (!local && !host) return;
    sessionRows.push({ id: 'task-' + task.id, kind: 'task', label: taskDisplayTitle(task),
      detail: local ? localLabel : (host?.name ?? '') + ' · ' + task.project, hostId, targetId: task.id });
  });
  if (!hostFilter || hostFilter === 'local') {
    rows.push({ id: 'new-global', kind: 'global', label: newGlobalLabel, detail: localLabel, hostId: 'local', targetId: '' });
  }
  const all = sessionRows.concat(rows);
  const terms = query.trim().toLocaleLowerCase().split(/\s+/).filter((term: string): boolean => !!term);
  return all.filter((row: QuickSwitchItem): boolean => terms.every((term: string): boolean =>
    (row.label + ' ' + row.detail).toLocaleLowerCase().includes(term))).slice(0, 80);
}
