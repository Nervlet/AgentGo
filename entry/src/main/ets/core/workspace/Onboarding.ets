import { localized } from '../../shared/i18n/Localization';
import { HostProfile, AuthenticationKind } from '../ssh/HostProfile';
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
  if (!draft.hostname.trim() || !draft.username.trim()) return localized($r('app.string.workspace_enter_the_host_address_and_login_username'));
  if (/[\s\/\0]/.test(draft.hostname.trim()) || /[\s\0]/.test(draft.username.trim())) {
    return localized($r('app.string.workspace_do_not_include_ssh_in_the_address_the_2'));
  }
  const port: number = Number(draft.port);
  if (!Number.isInteger(port) || port < 1 || port > 65535) return localized($r('app.string.workspace_enter_a_whole_number_port_from_1_to'));
  return '';
}

export function setupDirectoryError(directory: string): string {
  return /^(\/|~\/)/.test(directory.trim()) && !/[\r\n\0]/.test(directory) ? '' :
    localized($r('app.string.workspace_select_a_remote_working_directory'));
}

export function directoryProjectName(directory: string): string {
  return normalizeDirectory(directory).split('/').filter((part: string) => part.length > 0 && part !== '~').pop() || localized($r('app.string.workspace_remote_project'));
}

let nextSetupHostId: number = 0;

/** Save only a reusable host and the next onboarding step. SSH and project creation remain explicit next actions. */
export function prepareSetupHost(state: PersistedWorkbench, draft: SetupDraft, credentialId?: string,
  authentication?: AuthenticationKind): PersistedWorkbench {
  const clean = cleanSetup(draft);
  if (!clean) throw new Error(localized($r('app.string.workspace_invalid_connection_draft_enter_the_details_again')));
  if (credentialId !== undefined && (typeof credentialId !== 'string' || credentialId.length > 100 || /[\s\0]/.test(credentialId))) {
    throw new Error(localized($r('app.string.workspace_select_valid_login_credentials')));
  }
  if (authentication !== undefined && authentication !== 'password' && authentication !== 'privateKey') {
    throw new Error(localized($r('app.string.workspace_select_a_valid_authentication_method')));
  }
  let existing: HostProfile | undefined;
  if (clean.hostId) {
    existing = state.hosts.find((host: HostProfile) => host.id === clean.hostId && host.removed !== true);
    if (!existing) throw new Error(localized($r('app.string.workspace_this_connection_is_unavailable_select_another_host')));
    if (existing.localEnvironment === 'hishell') throw new Error(localized($r('app.string.settings_hishell_terminal_only')));
  } else {
    const error = setupHostError(clean); if (error) throw new Error(error);
    existing = state.hosts.find((host: HostProfile) => !host.localEnvironment && host.removed !== true &&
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
    credentialId: selectedCredentialId, localEnvironment: existing?.localEnvironment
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
    item.id === draft.hostId && item.removed !== true);
  if (!host) throw new Error(localized($r('app.string.workspace_select_a_saved_host_first')));
  if (host.localEnvironment === 'hishell') throw new Error(localized($r('app.string.settings_hishell_terminal_only')));
  const error: string = setupDirectoryError(draft.directory);
  if (error) throw new Error(error);
  const directory: string = normalizeDirectory(draft.directory);
  let project: ProjectProfile | undefined = state.projects.find((item: ProjectProfile) => item.locations.some((location: ProjectLocation) => location.retired !== true &&
      location.hostId === host.id && location.directory === directory));
  const projects: ProjectProfile[] = state.projects.slice();
  if (!project) {
    project = bindProjectLocation(newProject(directoryProjectName(directory)), host, directory);
    projects.push(project);
  }
  const location: ProjectLocation = project.locations.find((item: ProjectLocation) =>
    item.retired !== true && item.hostId === host.id && item.directory === directory)!;
  const task = newProjectTask(project, location, host, draft.prompt.trim().slice(0, 28) || localized($r('app.string.workspace_ssh_terminal')));
  task.draft = draft.prompt.trim();
  const workspaces: ProjectWorkspace[] = state.workspaces.slice();
  if (!workspaces.some((item: ProjectWorkspace) => item.id === workspaceKey(host.id, directory))) {
    workspaces.push(newWorkspace(host.id, directory));
  }
  return { version: CURRENT_WORKBENCH_VERSION, hosts: state.hosts.slice(), projects, tasks: [task].concat(state.tasks), workspaces,
    selectedTaskId: task.id, projectNavigation: state.projectNavigation };
}
