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
  selection?: SyncedModelChoice;
}
export interface SyncedModelChoice { provider: string; modelId: string; thinkingLevel: string; fastMode: boolean; }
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
    subscriptionContent: config.subscriptionUrl ? '' : config.subscriptionContent, mode: config.mode }) : '';
}
function projectProject(project: ProjectProfile): string {
  return JSON.stringify({ id: project.id, name: project.name,
    locations: project.locations.map((location: ProjectLocation): ProjectLocation => ({ id: location.id, hostId: location.hostId,
      directory: location.directory, label: location.label, retired: location.retired })), defaultLocationId: project.defaultLocationId });
}
export function projectWorkbench(state: PersistedWorkbench): SyncItem[] {
  const items: SyncItem[] = state.hosts.map((host: HostProfile) => syncItem('host', host.id, host.name, projectHost(host)));
  state.projects.forEach((project: ProjectProfile) => items.push(syncItem('project', project.id, project.name, projectProject(project))));
  state.tasks.filter((task: TaskSession) => !isGlobalTask(task) && !task.deletion && !task.forkDraft &&
    (!task.forkOrigin || task.forkOrigin.contextReady)).forEach((task: TaskSession) => {
    // The remote transcript is authoritative; sync only its locator and cached display metadata.
    const entry: SyncedSession = { id: task.id, hostId: task.hostId, projectId: task.projectId, title: task.title,
      locationId: task.locationId, directory: task.projectDirectory ?? task.directory };
    if (task.remoteHistory || task.messages.some((message) => message.role === 'user' || message.role === 'assistant'))
      entry.remoteHistory = true;
    items.push(syncItem('session', task.id, task.id, JSON.stringify(entry)));
  });
  const order: SyncedOrder = { hosts: state.hosts.map((host: HostProfile) => host.id),
    projects: state.projects.map((project: ProjectProfile) => project.id) };
  // Empty installations must not overwrite another device's ordering on first join.
  if (order.hosts.length || order.projects.length) items.push(syncItem('order', 'workspace', '', JSON.stringify(order)));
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
