import { HostProfile } from './HostProfile';
import { PersistedWorkbench, ProjectProfile, ProjectLocation, ProjectWorkspace, newProject, bindProjectLocation,
  newProjectTask, newWorkspace, normalizeDirectory, workspaceKey } from './WorkbenchModels';

export interface SetupDraft {
  step: number;
  hostId: string;
  hostname: string;
  username: string;
  port: string;
  directory: string;
  prompt: string;
}

export function emptySetup(): SetupDraft {
  return { step: 1, hostId: '', hostname: '', username: '', port: '22', directory: '', prompt: '' };
}

/** Unknown fields, including credentials, never enter local storage. Bad drafts do not discard tasks. */
export function cleanSetup(draft?: SetupDraft): SetupDraft | undefined {
  if (!draft || ![1, 2, 3].includes(draft.step) || typeof draft.hostId !== 'string' ||
    typeof draft.hostname !== 'string' || typeof draft.username !== 'string' || typeof draft.port !== 'string' ||
    typeof draft.directory !== 'string' || typeof draft.prompt !== 'string') return undefined;
  return { step: draft.step, hostId: draft.hostId, hostname: draft.hostname, username: draft.username,
    port: draft.port, directory: draft.directory, prompt: draft.prompt };
}

export function setupHostError(draft: SetupDraft): string {
  if (!draft.hostname.trim() || !draft.username.trim()) return '请填写主机地址和登录用户名';
  if (/\s|\//.test(draft.hostname.trim()) || /\s/.test(draft.username.trim())) {
    return '地址无需 ssh:// 前缀，主机地址和用户名不能包含空格';
  }
  const port: number = Number(draft.port);
  if (!Number.isInteger(port) || port < 1 || port > 65535) return '端口请输入 1–65535 之间的整数';
  return '';
}

export function setupDirectoryError(directory: string): string {
  return /^(\/|~\/)/.test(directory.trim()) && !/[\r\n\0]/.test(directory) ? '' :
    '请输入 / 或 ~/ 开头的远程目录';
}

export function directoryProjectName(directory: string): string {
  return normalizeDirectory(directory).split('/').filter((part: string) => part.length > 0 && part !== '~').pop() || '远程项目';
}

/** Finish locally without connecting or sending. Reuse the same project/location when it already exists. */
export function finishSetup(state: PersistedWorkbench, draft: SetupDraft): PersistedWorkbench {
  const host: HostProfile | undefined = state.hosts.find((item: HostProfile) => item.id === draft.hostId && item.isDemo !== true);
  if (!host) throw new Error('请先选择一台已保存的机器');
  const error: string = setupDirectoryError(draft.directory);
  if (error) throw new Error(error);
  if (!draft.prompt.trim()) throw new Error('请填写第一个任务的要求');
  const directory: string = normalizeDirectory(draft.directory);
  let project: ProjectProfile | undefined = state.projects.find((item: ProjectProfile) => !item.isDemo &&
    item.locations.some((location: ProjectLocation) => location.hostId === host.id && location.directory === directory));
  const projects: ProjectProfile[] = state.projects.slice();
  if (!project) {
    project = bindProjectLocation(newProject(directoryProjectName(directory), false), host, directory);
    projects.push(project);
  }
  const location: ProjectLocation = project.locations.find((item: ProjectLocation) => item.hostId === host.id && item.directory === directory)!;
  const task = newProjectTask(project, location, host, draft.prompt.trim().slice(0, 28));
  task.draft = draft.prompt.trim();
  const workspaces: ProjectWorkspace[] = state.workspaces.slice();
  if (!workspaces.some((item: ProjectWorkspace) => item.id === workspaceKey(host.id, directory))) {
    workspaces.push(newWorkspace(host.id, directory));
  }
  return { version: 2, hosts: state.hosts.slice(), projects, tasks: [task].concat(state.tasks), workspaces,
    selectedTaskId: task.id };
}
