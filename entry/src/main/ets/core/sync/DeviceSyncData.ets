import { AgentModelPreferences } from '../agent/AgentModelPreferences';
import { validModelChoice } from '../agent/AgentModelChoice';
import { AgentModel } from '../agent/AgentProtocol';
import { localized } from '../../shared/i18n/Localization';
import { util } from '@kit.ArkTS';
import { ApplicationWorkbench, mergeWorkbench } from '../application/ApplicationWorkbench';
import { AgentAccountRuntime } from '../agent/AgentAccountRuntime';
import { AgentAccountInfo, AgentProvider, agentProviderLabel } from '../agent/AgentAccount';
import { AgentRuntime } from '../agent/AgentRuntime';
import { LocalAgentRuntime } from '../agent/local/LocalAgentRuntime';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { CredentialInfo, CredentialSyncGuard, syncCredentialInfo } from '../credentials/Credential';
import { HostProfile, parseHostProfile } from '../ssh/HostProfile';
import { SshRuntime } from '../ssh/SshRuntime';
import { NetworkProxyRuntime } from '../network/NetworkProxyRuntime';
import { NetworkProxyConfig } from '../network/NetworkProxyModels';
import { PersistedWorkbench, TaskSession, ProjectProfile, ProjectLocation, isGlobalTask } from '../workspace/WorkbenchModels';
import { copyTaskSession } from '../workspace/WorkbenchManagement';
import { SyncCapture, SyncDataPort, SyncItem, SyncKind, SyncReceipt } from './SyncModels';
import { SyncedCredential, SyncedSession, SyncedModel, SyncedOrder, projectWorkbench,
  projectModel, projectNetwork, projectHost, syncItem, validSyncedModel, deviceWorkbenchIds, projectWorkbenchOrder } from './SyncProjection';

function expectedPayload(receipt?: SyncReceipt): string { return receipt && !receipt.deleted ? receipt.payload : ''; }
function idValid(value: string): boolean { return typeof value === 'string' && /^[a-zA-Z0-9_-]{1,100}$/.test(value); }
function directoryValid(value: string): boolean {
  return typeof value === 'string' && value.length > 0 && value.length <= 4096 &&
    (value.startsWith('/') || value === '~' || value.startsWith('~/')) && !/[\u0000-\u001f\u007f]/.test(value);
}
function applySyncedOrder<T>(items: T[], ids: string[], local: Set<string>, idOf: (item: T) => string): T[] {
  const shared = new Map<string, T>();
  items.forEach(item => { if (!local.has(idOf(item))) shared.set(idOf(item), item); });
  const ordered: T[] = [];
  ids.forEach(id => {
    const item = shared.get(id);
    if (item !== undefined) { ordered.push(item); shared.delete(id); }
  });
  shared.forEach(item => ordered.push(item));
  let cursor = 0;
  return items.map(item => local.has(idOf(item)) ? item : ordered[cursor++]);
}

/** A strict allowlist: runtime state, transcripts, drafts, OAuth tokens and trust decisions never enter cloud storage. */
export class DeviceSyncData implements SyncDataPort {
  waitingForCredentials: boolean = false;
  private state: ApplicationWorkbench;
  private access: () => CredentialSyncGuard | undefined;
  private hasFileEdits: (id: string) => boolean;
  private importedOrder?: string;
  constructor(state: ApplicationWorkbench, access: () => CredentialSyncGuard | undefined,
    hasFileEdits: (id: string) => boolean = (): boolean => false) {
    this.state = state; this.access = access; this.hasFileEdits = hasFileEdits;
  }
  beginMerge(receipts: SyncReceipt[]): void {
    const actual = projectWorkbenchOrder(this.state.snapshot());
    const expected = receipts.find((receipt: SyncReceipt) => receipt.key === 'order/workspace');
    this.importedOrder = actual === expectedPayload(expected) ? actual : undefined;
  }
  private busy(task: TaskSession): boolean {
    const view = AgentRuntime.manager().view(task.id);
    return view.busy || view.connected || !!view.snapshot?.activeRunId || !!view.pendingOperation;
  }
  private hostBusy(state: PersistedWorkbench, id: string): boolean {
    return this.hasFileEdits(id) || state.tasks.some((task: TaskSession) => task.hostId === id && this.busy(task)) ||
      state.workspaces.some((workspace) => workspace.hostId === id && workspace.tabs.some((tab) => tab.kind === 'terminal' &&
        !['idle', 'failed', 'closed'].includes(SshRuntime.manager().state(tab.id).phase)));
  }
  private modelBusy(accountId: string): boolean {
    return this.state.snapshot().tasks.some((task: TaskSession): boolean => {
      if (!isGlobalTask(task)) return AgentRuntime.manager().view(task.id).accountId === accountId && this.busy(task);
      const view = LocalAgentRuntime.manager().view(task.id);
      return view.accountId === accountId && (view.busy || view.paused === true || !!view.snapshot?.activeRunId);
    });
  }
  private async missingReplacement(oldId: string | undefined, nextId: string | undefined, kind: string): Promise<boolean> {
    if (!nextId) return false;
    const credentials = await CredentialRuntime.vault().list(['privateKey', 'password', 'apiKey']);
    if (credentials.some(info => info.deviceOnly && info.id === nextId)) return true;
    if (!oldId || oldId === nextId) return false;
    const missing = credentials.some((info: CredentialInfo) => info.id === oldId) &&
      !credentials.some((info: CredentialInfo) => info.id === nextId && info.kind === kind);
    if (missing) this.waitingForCredentials = true;
    return missing;
  }
  private sessions(items: SyncItem[], tasks: TaskSession[]): SyncItem[] {
    return items.filter((item: SyncItem) => item.kind !== 'session' || tasks.some((task: TaskSession) =>
      item.key === 'session/' + task.id && (task.messages.length > 0 || AgentRuntime.manager().isEnabled(task.id))));
  }
  async capture(): Promise<SyncCapture> {
    const guard = this.access();
    const accounts = await AgentAccountRuntime.store().list();
    const saved = this.state.durableSnapshot();
    const items = this.sessions(projectWorkbench(saved), saved.tasks);
    accounts.filter((account: AgentAccountInfo) => account.authType !== 'oauth').forEach((account: AgentAccountInfo) =>
      items.push(syncItem('model', account.provider, agentProviderLabel(account.provider), projectModel(account))));
    const preference = AgentModelPreferences.get();
    if (preference) items.push(syncItem('preference', 'model', '', JSON.stringify(preference)));
    const complete: SyncKind[] = ['host', 'model', 'project', 'session', 'order', 'preference'];
    if (guard) {
      guard();
      const credentials = (await CredentialRuntime.vault().list(['privateKey', 'password', 'apiKey'])).filter(info => !info.deviceOnly);
      guard();
      await CredentialRuntime.vault().protectForSync(credentials.map((info: CredentialInfo) => info.id), guard);
      for (const info of credentials) {
        const secret = await CredentialRuntime.vault().readForSync(info.id, info.kind, guard);
        try { items.push(syncItem('credential', info.id, info.name, JSON.stringify({ info: syncCredentialInfo(info), secret }))); }
        finally { secret.secret = ''; secret.passphrase = ''; }
      }
      const targets = ['local'].concat(saved.hosts.filter(host => !host.removed && !host.localEnvironment).map(host => host.id));
      for (const target of targets) {
        guard();
        const payload = projectNetwork(await NetworkProxyRuntime.load(target));
        guard();
        if (payload) items.push(syncItem('network', target, target === 'local' ? '' :
          this.state.durableSnapshot().hosts.find((host: HostProfile) => host.id === target)?.name ?? '', payload));
      }
      complete.push('credential', 'network');
    }
    return { items, complete };
  }
  private async current(item: SyncItem, guard?: CredentialSyncGuard): Promise<string> {
    const id = item.key.slice(item.kind.length + 1);
    if (item.kind === 'preference') return JSON.stringify(AgentModelPreferences.get()) ?? '';
    if (item.kind === 'credential') {
      if (!guard) throw new Error('SYNC_CANCELLED');
      guard();
      const info = (await CredentialRuntime.vault().list(['privateKey', 'password', 'apiKey'])).find((info) => info.id === id);
      guard();
      if (!info || info.deviceOnly) return '';
      const secret = await CredentialRuntime.vault().readForSync(info.id, info.kind, guard);
      try { return JSON.stringify({ info: syncCredentialInfo(info), secret }); } finally { secret.secret = ''; secret.passphrase = ''; }
    }
    if (item.kind === 'network') {
      if (!guard) throw new Error('SYNC_CANCELLED');
      guard();
      if (this.state.snapshot().hosts.some(host => host.id === id && !!host.localEnvironment)) return '';
      const config = await NetworkProxyRuntime.load(id);
      guard();
      return projectNetwork(config);
    }
    const accounts = await AgentAccountRuntime.store().list();
    if (item.kind === 'model') {
      const account = accounts.find((value) => value.provider === id && value.authType !== 'oauth');
      return account ? projectModel(account) : '';
    }
    const state = this.state.snapshot();
    const items = this.sessions(projectWorkbench(state), state.tasks);
    return items.find((value: SyncItem) => value.key === item.key)?.payload ?? '';
  }
  async apply(item: SyncItem, expected?: SyncReceipt): Promise<boolean> {
    const id = item.key.slice(item.kind.length + 1);
    if (!idValid(id)) throw new Error('SYNC_INVALID');
    const sensitive = item.kind === 'credential' || item.kind === 'network';
    const guard = sensitive ? this.access() : undefined;
    if (sensitive && !guard) return false;
    const actual = await this.current(item, guard);
    guard?.();
    const scope = deviceWorkbenchIds(this.state.snapshot());
    if (((item.kind === 'host' || item.kind === 'network') && scope.hosts.has(id)) ||
      (item.kind === 'project' && scope.projects.has(id)) || (item.kind === 'session' && scope.sessions.has(id))) return false;
    if (actual === (item.deleted ? '' : item.payload)) return true;
    if (actual !== expectedPayload(expected) && !(item.kind === 'order' && actual === this.importedOrder)) return false;
    if (item.kind === 'preference') {
      if (id !== 'model') throw new Error('SYNC_INVALID');
      const choice = item.deleted ? undefined : JSON.parse(item.payload) as AgentModel;
      if (!validModelChoice(choice)) throw new Error('SYNC_INVALID');
      if ((JSON.stringify(AgentModelPreferences.get()) ?? '') !== actual) return false;
      AgentModelPreferences.save(choice); return true;
    }
    if (item.kind === 'credential') return this.credential(item, id, guard!, expected);
    if (item.kind === 'model') return this.model(item, id, expected);
    if (item.kind === 'network') {
      if (id !== 'local' && !this.state.snapshot().hosts.some((host: HostProfile) => host.id === id && !host.removed)) return false;
      const config = item.deleted ? new NetworkProxyConfig() : JSON.parse(item.payload) as NetworkProxyConfig;
      return NetworkProxyRuntime.applySynced(id, config, expectedPayload(expected), guard);
    }
    const before = this.state.snapshot();
    const next = this.state.snapshot();
    const beforeOrder = projectWorkbenchOrder(before);
    if (item.kind === 'order' && beforeOrder !== actual) return false;
    const trackOrder = this.importedOrder !== undefined && beforeOrder === this.importedOrder;
    if (item.kind === 'host') {
      if (this.hostBusy(before, id)) return false;
      if (item.deleted) {
        if (before.projects.some((project: ProjectProfile) => project.locations.some((location) => location.hostId === id)) ||
          before.tasks.some((task: TaskSession) => task.hostId === id)) return false;
        next.hosts = next.hosts.filter((host: HostProfile) => host.id !== id);
        next.workspaces = next.workspaces.filter((workspace) => workspace.hostId !== id);
      } else {
        const value = JSON.parse(item.payload) as HostProfile;
        if (value.id !== id || value.localEnvironment !== undefined) throw new Error('SYNC_INVALID');
        const host = parseHostProfile({ name: value.name, hostname: value.hostname, port: String(value.port),
          username: value.username, authentication: value.authentication, credentialId: value.credentialId }, id);
        if (host.authentication !== 'password' && host.authentication !== 'privateKey') throw new Error('SYNC_INVALID');
        if (await this.missingReplacement(before.hosts.find((host) => host.id === id)?.credentialId,
          host.credentialId, host.authentication)) return false;
        host.removed = value.removed;
        if (host.removed !== undefined && typeof host.removed !== 'boolean') throw new Error('SYNC_INVALID');
        if (host.removed) host.credentialId = undefined;
        next.hosts = next.hosts.filter((value: HostProfile) => value.id !== id).concat([host]);
        next.projects = next.projects.map((project: ProjectProfile): ProjectProfile => {
          if (!project.locations.some((location) => location.hostId === id)) return project;
          const locations = project.locations.map((location: ProjectLocation): ProjectLocation => ({ id: location.id, hostId: location.hostId,
            directory: location.directory, label: location.label, retired: location.hostId === id ? host.removed : location.retired }));
          return { id: project.id, name: project.name, locations,
            defaultLocationId: host.removed ? '' : locations.find((location) => !location.retired)?.id ?? '' };
        });
      }
    } else if (item.kind === 'project') {
      if (item.deleted) {
        if (before.tasks.some((task: TaskSession) => task.projectId === id)) return false;
        next.projects = next.projects.filter((project: ProjectProfile) => project.id !== id);
      } else {
        const value = JSON.parse(item.payload) as ProjectProfile;
        if (value.id !== id || typeof value.name !== 'string' || !value.name.trim() || value.name.length > 80 ||
          !Array.isArray(value.locations) || value.locations.length !== 1 ||
          value.defaultLocationId !== (value.locations[0].retired ? '' : value.locations[0].id) ||
          !idValid(value.locations[0].id) || !idValid(value.locations[0].hostId) ||
          !directoryValid(value.locations[0].directory) || typeof value.locations[0].label !== 'string') throw new Error('SYNC_INVALID');
        if (!before.hosts.some((host: HostProfile) => !host.localEnvironment && host.id === value.locations[0].hostId &&
          (host.removed === true) === (value.locations[0].retired === true))) return false;
        const old = before.projects.find((project: ProjectProfile) => project.id === id);
        if (old && old.locations.some((location) => !value.locations.some((next) => next.id === location.id &&
          next.hostId === location.hostId && next.directory === location.directory)) && before.tasks.some((task) => task.projectId === id)) return false;
        const clean: ProjectProfile = { id, name: value.name, defaultLocationId: value.defaultLocationId,
          locations: value.locations.map((location: ProjectLocation): ProjectLocation => ({ id: location.id, hostId: location.hostId,
            directory: location.directory, label: location.label, retired: location.retired })) };
        next.projects = next.projects.filter((project: ProjectProfile) => project.id !== id).concat([clean]);
        next.tasks = next.tasks.map((task: TaskSession): TaskSession => {
          if (task.projectId !== id) return task;
          const changed = copyTaskSession(task); changed.project = value.name; return changed;
        });
      }
    } else if (item.kind === 'session') {
      if (!await this.session(item, id, before, next)) return false;
    } else if (item.kind === 'order' && !item.deleted) {
      const order = JSON.parse(item.payload) as SyncedOrder;
      if (!Array.isArray(order.hosts) || !Array.isArray(order.projects) || !order.hosts.every(idValid) ||
        !order.projects.every(idValid)) throw new Error('SYNC_INVALID');
      next.hosts = applySyncedOrder(next.hosts, order.hosts, scope.hosts, (host: HostProfile) => host.id);
      next.projects = applySyncedOrder(next.projects, order.projects, scope.projects, (project: ProjectProfile) => project.id);
    }
    const imported = projectWorkbenchOrder(mergeWorkbench(before, next, before));
    await this.state.commit(before, next);
    // Structural imports affect ordering too. Track only our own changes; concurrent local edits still conflict.
    this.importedOrder = trackOrder && projectWorkbenchOrder(this.state.snapshot()) === imported ? imported : undefined;
    return true;
  }
  private async credential(item: SyncItem, id: string, guard: CredentialSyncGuard, expected?: SyncReceipt): Promise<boolean> {
    const state = this.state.snapshot();
    const accounts = await AgentAccountRuntime.store().list();
    guard();
    if (accounts.some((account: AgentAccountInfo) => account.credentialId === id && this.modelBusy(account.id)) ||
      state.hosts.some((host: HostProfile) => host.credentialId === id && this.hostBusy(state, host.id))) return false;
    if (item.deleted) {
      if (accounts.some((account: AgentAccountInfo) => account.credentialId === id) ||
        this.state.snapshot().hosts.some((host: HostProfile) => host.credentialId === id)) return false;
    }
    const value = item.deleted ? undefined : JSON.parse(item.payload) as SyncedCredential;
    try { return await CredentialRuntime.vault().applySynced(id, value?.info, value?.secret, expectedPayload(expected), guard); }
    finally { if (value?.secret) { value.secret.secret = ''; value.secret.passphrase = ''; } }
  }
  private async model(item: SyncItem, provider: string, expected?: SyncReceipt): Promise<boolean> {
    const old = (await AgentAccountRuntime.store().list()).find((account: AgentAccountInfo) => account.provider === provider);
    if (old?.authType === 'oauth' || old && this.modelBusy(old.id)) return false;
    let account: AgentAccountInfo | undefined;
    if (!item.deleted) {
      const value = JSON.parse(item.payload) as SyncedModel;
      if (!validSyncedModel(value) || value.provider !== provider) throw new Error('SYNC_INVALID');
      if (await this.missingReplacement(old?.credentialId, value.credentialId, 'apiKey')) return false;
      const now = Math.max(Date.now(), (old?.updatedAt ?? -1) + 1);
      account = { id: old?.id ?? util.generateRandomUUID(true), provider: value.provider, baseUrl: value.baseUrl,
        config: value.config, credentialId: value.credentialId, authType: 'apiKey',
        validation: 'unverified', validatedAt: 0, createdAt: old?.createdAt ?? now, updatedAt: now };
    }
    return AgentAccountRuntime.store().applySynced(account, provider, expectedPayload(expected));
  }
  private async session(item: SyncItem, id: string, before: PersistedWorkbench, next: PersistedWorkbench): Promise<boolean> {
    const old = before.tasks.find((task: TaskSession) => task.id === id);
    if (old && (isGlobalTask(old) || this.busy(old) || old.deletion || old.forkDraft || old.draft || old.attachments?.length)) return false;
    if (item.deleted) {
      if (before.selectedTaskId === id) return false;
      next.tasks = next.tasks.filter((task: TaskSession) => task.id !== id); return true;
    }
    const value = JSON.parse(item.payload) as SyncedSession;
    if (value.id !== id || !idValid(value.hostId) || !idValid(value.projectId) || !idValid(value.locationId) ||
      !directoryValid(value.directory) ||
      typeof value.title !== 'string' || value.title.length > 200 ||
      value.remoteHistory !== undefined && typeof value.remoteHistory !== 'boolean') throw new Error('SYNC_INVALID');
    const project = before.projects.find((project: ProjectProfile) => project.id === value.projectId &&
      project.locations.some((location) => location.id === value.locationId && location.hostId === value.hostId &&
        location.directory === value.directory));
    if (!project || deviceWorkbenchIds(before).projects.has(project.id)) return false;
    if (old && (old.hostId !== value.hostId || old.projectId !== value.projectId || old.locationId !== value.locationId ||
      (old.projectDirectory ?? old.directory) !== value.directory)) throw new Error('SYNC_INVALID');
    // Model selection belongs to the remote session, not to a second cloud copy.
    const task: TaskSession = old ? copyTaskSession(old) : { id, scope: 'project', hostId: value.hostId,
      projectId: value.projectId, locationId: value.locationId, directory: value.directory,
      project: project.name, title: value.title || localized($r('app.string.application_new_chat')),
      titleSource: 'auto', titleRevision: 0, agent: 'pi', status: 'idle', draft: '', messages: [], reviewed: true };
    task.title = value.title || task.title;
    task.remoteHistory = value.remoteHistory;
    // Reading the remote session later supplies its authoritative title, transcript and execution directory.
    next.tasks = next.tasks.filter((task: TaskSession) => task.id !== id).concat([task]);
    AgentRuntime.manager().rememberSyncSession(id);
    return true;
  }
}
