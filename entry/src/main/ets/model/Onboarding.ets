import { HostProfile, AuthenticationKind } from './HostProfile';
import { PersistedWorkbench, ProjectProfile, ProjectLocation, ProjectWorkspace, newProject, bindProjectLocation,
  newProjectTask, newWorkspace, normalizeDirectory, workspaceKey, CURRENT_WORKBENCH_VERSION } from './WorkbenchModels';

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
  if (/[\s\/\0]/.test(draft.hostname.trim()) || /[\s\0]/.test(draft.username.trim())) {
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

let nextSetupHostId: number = 0;

/** Save only a reusable host and the next onboarding step. SSH and project creation remain explicit next actions. */
export function prepareSetupHost(state: PersistedWorkbench, draft: SetupDraft, credentialId?: string,
  authentication?: AuthenticationKind): PersistedWorkbench {
  const clean = cleanSetup(draft);
  if (!clean) throw new Error('连接草稿无效，请重新填写');
  if (credentialId !== undefined && (typeof credentialId !== 'string' || credentialId.length > 100 || /[\s\0]/.test(credentialId))) {
    throw new Error('请选择有效的登录凭据');
  }
  if (authentication !== undefined && authentication !== 'password' && authentication !== 'privateKey') {
    throw new Error('请选择有效的认证方式');
  }
  let existing: HostProfile | undefined;
  if (clean.hostId) {
    existing = state.hosts.find((host: HostProfile) => host.id === clean.hostId && host.isDemo !== true && host.removed !== true);
    if (!existing) throw new Error('这台连接已不可用，请选择其他机器');
  } else {
    const error = setupHostError(clean); if (error) throw new Error(error);
    existing = state.hosts.find((host: HostProfile) => host.isDemo !== true && host.removed !== true &&
      host.hostname.toLowerCase() === clean.hostname.trim().toLowerCase() && host.port === Number(clean.port) &&
      host.username === clean.username.trim());
  }
  nextSetupHostId += 1;
  const selectedCredentialId = credentialId === undefined ?
    (authentication !== undefined && authentication !== existing?.authentication ? undefined : existing?.credentialId) :
    (credentialId || undefined);
  const host: HostProfile = {
    id: existing?.id ?? 'host-setup-' + Date.now() + '-' + nextSetupHostId,
    name: existing?.name ?? clean.hostname.trim(), hostname: existing?.hostname ?? clean.hostname.trim(),
    username: existing?.username ?? clean.username.trim(), port: existing?.port ?? Number(clean.port),
    authentication: authentication ?? existing?.authentication ?? 'privateKey',
    credentialId: selectedCredentialId, isDemo: false
  };
  const hosts = existing ? state.hosts.map((item: HostProfile) => item.id === host.id ? host : item) : state.hosts.concat([host]);
  const setupDraft: SetupDraft = { step: 2, hostId: host.id, hostname: host.hostname, username: host.username,
    port: host.port.toString(), directory: clean.directory, prompt: clean.prompt };
  return { version: CURRENT_WORKBENCH_VERSION, hosts, projects: state.projects.slice(), tasks: state.tasks.slice(),
    workspaces: state.workspaces.slice(), selectedTaskId: state.selectedTaskId, setupDraft, projectNavigation: state.projectNavigation };
}

/** Finish locally without connecting or sending. Reuse the same project/location when it already exists. */
export function finishSetup(state: PersistedWorkbench, draft: SetupDraft): PersistedWorkbench {
  const host: HostProfile | undefined = state.hosts.find((item: HostProfile) =>
    item.id === draft.hostId && item.isDemo !== true && item.removed !== true);
  if (!host) throw new Error('请先选择一台已保存的机器');
  const error: string = setupDirectoryError(draft.directory);
  if (error) throw new Error(error);
  const directory: string = normalizeDirectory(draft.directory);
  let project: ProjectProfile | undefined = state.projects.find((item: ProjectProfile) => !item.isDemo && item.archived !== true &&
    item.locations.some((location: ProjectLocation) => location.retired !== true &&
      location.hostId === host.id && location.directory === directory));
  const projects: ProjectProfile[] = state.projects.slice();
  if (!project) {
    project = bindProjectLocation(newProject(directoryProjectName(directory), false), host, directory);
    projects.push(project);
  }
  const location: ProjectLocation = project.locations.find((item: ProjectLocation) =>
    item.retired !== true && item.hostId === host.id && item.directory === directory)!;
  const task = newProjectTask(project, location, host, draft.prompt.trim().slice(0, 28) || 'SSH 终端');
  task.draft = draft.prompt.trim();
  const workspaces: ProjectWorkspace[] = state.workspaces.slice();
  if (!workspaces.some((item: ProjectWorkspace) => item.id === workspaceKey(host.id, directory))) {
    workspaces.push(newWorkspace(host.id, directory));
  }
  return { version: CURRENT_WORKBENCH_VERSION, hosts: state.hosts.slice(), projects, tasks: [task].concat(state.tasks), workspaces,
    selectedTaskId: task.id, projectNavigation: state.projectNavigation };
}
