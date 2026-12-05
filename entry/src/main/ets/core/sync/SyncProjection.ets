import { AgentAccountInfo, AgentProvider, validAgentProvider, normalizeAgentAccountBaseUrl,
  normalizeAgentProviderConfig } from '../agent/AgentAccount';
import { AgentProviderConfig } from '../agent/AgentAccount';
import { CredentialInfo, CredentialSecret } from '../credentials/Credential';
import { HostProfile } from '../ssh/HostProfile';
import { PersistedWorkbench, ProjectProfile, ProjectLocation, TaskSession, isGlobalTask } from '../workspace/WorkbenchModels';
import { NetworkProxyConfig } from '../network/NetworkProxyModels';
import { SyncItem, SyncKind } from './SyncModels';

export interface SyncedModel { provider: AgentProvider; baseUrl: string; config?: AgentProviderConfig; credentialId: string; }
export interface SyncedCredential { info: CredentialInfo; secret: CredentialSecret; }
export interface SyncedSession {
  id: string;
  hostId: string;
  projectId: string;
  locationId: string;
  directory: string;
  title: string;
  remoteHistory?: boolean;
}
export interface SyncedOrder { hosts: string[]; projects: string[]; }
export function syncItem(kind: SyncKind, id: string, label: string, payload: string): SyncItem {
  return { key: kind + '/' + id, kind, label, payload, deleted: false };
}
export function projectHost(host: HostProfile): string {
  return JSON.stringify({ id: host.id, name: host.name, hostname: host.hostname, port: host.port,
    username: host.username, authentication: host.authentication, credentialId: host.credentialId, removed: host.removed });
}
export function projectModel(account: AgentAccountInfo): string {
  return JSON.stringify({ provider: account.provider, baseUrl: account.baseUrl, config: account.config, credentialId: account.credentialId });
}
export function projectNetwork(config: NetworkProxyConfig): string {
  return config.subscriptionUrl || config.subscriptionContent ? JSON.stringify({ subscriptionUrl: config.subscriptionUrl,
    subscriptionContent: config.subscriptionUrl ? '' : config.subscriptionContent }) : '';
}
function projectProject(project: ProjectProfile): string {
  return JSON.stringify({ id: project.id, name: project.name,
    locations: project.locations.map((location: ProjectLocation): ProjectLocation => ({ id: location.id, hostId: location.hostId,
      directory: location.directory, label: location.label, retired: location.retired })), defaultLocationId: project.defaultLocationId });
}
export interface DeviceWorkbenchIds { hosts: Set<string>; projects: Set<string>; sessions: Set<string>; }
/** A device-only loopback endpoint owns its dependent records and their ordering. */
export function deviceWorkbenchIds(state: PersistedWorkbench): DeviceWorkbenchIds {
  const hosts = new Set<string>(state.hosts.filter(host => !!host.localEnvironment).map(host => host.id));
  const projects = new Set<string>(state.projects.filter(project => project.locations.some(location => hosts.has(location.hostId)))
    .map(project => project.id));
  const sessions = new Set<string>(state.tasks.filter(task => hosts.has(task.hostId) || projects.has(task.projectId)).map(task => task.id));
  return { hosts, projects, sessions };
}
export function projectWorkbenchOrder(state: PersistedWorkbench, local: DeviceWorkbenchIds = deviceWorkbenchIds(state)): string {
  const order: SyncedOrder = { hosts: state.hosts.filter(host => !local.hosts.has(host.id)).map(host => host.id),
    projects: state.projects.filter(project => !local.projects.has(project.id)).map(project => project.id) };
  return order.hosts.length || order.projects.length ? JSON.stringify(order) : '';
}
export function projectWorkbench(state: PersistedWorkbench): SyncItem[] {
  const local = deviceWorkbenchIds(state);
  const items: SyncItem[] = state.hosts.filter(host => !local.hosts.has(host.id))
    .map(host => syncItem('host', host.id, host.name, projectHost(host)));
  state.projects.filter(project => !local.projects.has(project.id))
    .forEach(project => items.push(syncItem('project', project.id, project.name, projectProject(project))));
  state.tasks.filter((task: TaskSession) => !isGlobalTask(task) && !local.sessions.has(task.id) && !task.deletion && !task.forkDraft &&
    (!task.forkOrigin || task.forkOrigin.contextReady)).forEach((task: TaskSession) => {
    // The remote transcript is authoritative; sync only its locator and cached display metadata.
    const entry: SyncedSession = { id: task.id, hostId: task.hostId, projectId: task.projectId, title: task.title,
      locationId: task.locationId, directory: task.projectDirectory ?? task.directory };
    if (task.remoteHistory || task.messages.some((message) => message.role === 'user' || message.role === 'assistant'))
      entry.remoteHistory = true;
    items.push(syncItem('session', task.id, task.id, JSON.stringify(entry)));
  });
  const order = projectWorkbenchOrder(state, local);
  // Empty sync scope must not overwrite another device's ordering on first join.
  if (order) items.push(syncItem('order', 'workspace', '', order));
  return items;
}
export function validSyncedModel(value: SyncedModel): boolean {
  if (!value || !validAgentProvider(value.provider) || value.provider === 'openai-codex' ||
    typeof value.baseUrl !== 'string' || typeof value.credentialId !== 'string' ||
    !/^[a-zA-Z0-9-]{1,100}$/.test(value.credentialId)) return false;
  try {
    return normalizeAgentAccountBaseUrl(value.provider, value.baseUrl) === value.baseUrl &&
      JSON.stringify(normalizeAgentProviderConfig(value.provider, value.config)) === JSON.stringify(value.config);
  } catch (_) { return false; }
}
