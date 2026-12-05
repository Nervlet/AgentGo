import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { HostProfile } from '../ssh/HostProfile';
import { SshExecChannel } from '../ssh/SshExecChannel';
import { SshConnectionState } from '../ssh/SshConnectionState';
import { nativeSshDataTransport } from '../ssh/SshCore';
import { KnownHostsStore } from '../ssh/KnownHostsStore';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { AgentRpcClient, AgentRemoteError } from '../agent/AgentRpcClient';
import { AgentParams, AgentResult, AgentRuntimeUpdateStatus } from '../agent/AgentProtocol';
import { AGENT_API_VERSION } from '../agent/AgentHandshake';
import { connectRemoteAgent } from '../agent/RemoteAgentConnection';
import { RemoteRuntimeUpdates, RuntimeUpdatePhase, RuntimeUpdateProgress } from '../agent/RemoteRuntimeUpdates';
import { RemoteBootstrap, RemoteInstallation, REMOTE_INSTALLATION_MISSING_EXIT_CODE, REMOTE_INSTALLATION_MISSING_SENTINEL,
  REMOTE_SERVICE_MISSING_EXIT_CODE, REMOTE_SERVICE_MISSING_SENTINEL } from '../agent/RemoteBootstrap';
import { RemoteInstallationCache } from '../agent/RemoteInstallationCache';

class ProxyConnection {
  host: HostProfile;
  channel?: SshExecChannel;
  rpc?: AgentRpcClient;
  ready: boolean = false;
  capabilities: string[] = [];
  connecting?: Promise<void>;
  interactionMessage: string = '';
  constructor(host: HostProfile) { this.host = { id: host.id, name: host.name, hostname: host.hostname,
    port: host.port, username: host.username, authentication: host.authentication, credentialId: host.credentialId,
    localEnvironment: host.localEnvironment, removed: host.removed }; }
}

/** Plugin management never creates an empty conversation or bypasses SSH host trust. */
export class NetworkProxyRemote {
  private context: common.UIAbilityContext;
  private connections: Map<string, ProxyConnection> = new Map<string, ProxyConnection>();
  private channels: Set<SshExecChannel> = new Set<SshExecChannel>();
  private installations: RemoteInstallationCache;
  private trust: KnownHostsStore;
  private closed: boolean = false;
  private capability: string;
  private purpose: string;
  private progress: (targetId: string, message: string) => void;
  private updates: boolean;
  private updateProgress?: RuntimeUpdateProgress;
  constructor(context: common.UIAbilityContext, progress: (targetId: string, message: string) => void,
    capability: string = 'plugins.configure', purpose: string = 'network-proxy', updates: boolean = true,
    updateProgress?: RuntimeUpdateProgress) {
    this.updates = updates; this.updateProgress = updateProgress;
    if (updates) RemoteRuntimeUpdates.configure((listener: RuntimeUpdateProgress) =>
      new NetworkProxyRemote(context, (): void => {}, 'maintenance.idle', 'runtime-update', false, listener));
    this.capability = capability; this.purpose = purpose;
    this.context = context; this.installations = new RemoteInstallationCache(context);
    this.trust = new KnownHostsStore(context); this.progress = progress;
  }
  private channel(connection: ProxyConnection, onData: (data: string) => void): SshExecChannel {
    if (this.closed) throw new Error(localized($r('app.string.settings_core_app_closed_86')));
    const channel = new SshExecChannel(nativeSshDataTransport(), this.trust, CredentialRuntime.connections(),
      (state: SshConnectionState): void => {
        if (state.requiresInteraction && (state.phase === 'verify' || state.phase === 'auth')) {
          connection.interactionMessage = localized($r('app.string.settings_core_connect_this_machine_in_the_workbench_first_confirm_its_fing_87'));
          this.progress(connection.host.id, connection.interactionMessage);
          channel.close();
        } else if (state.phase === 'error' || state.phase === 'closed') {
          this.channels.delete(channel);
          // SshExecChannel publishes before settling ready/done. Closing here can
          // erase a short exec's exit code, including the missing-runtime sentinel.
          if (connection.channel === channel) connection.ready = false;
        }
      }, onData);
    this.channels.add(channel); return channel;
  }
  private closeConnection(connection: ProxyConnection): void {
    connection.ready = false;
    const rpc = connection.rpc; const channel = connection.channel;
    connection.rpc = undefined; connection.channel = undefined;
    rpc?.close(); channel?.close();
  }
  private async attach(connection: ProxyConnection, installation: RemoteInstallation): Promise<AgentResult> {
    this.closeConnection(connection);
    const channel = this.channel(connection, (data: string): void => connection.rpc?.receive(data));
    connection.channel = channel;
    const rpc = new AgentRpcClient(channel, (): void => {}, (): void => {
      if (connection.rpc === rpc) { connection.ready = false; channel.close(); }
    });
    connection.rpc = rpc;
    await channel.open(connection.host, installation.command); await channel.ready;
    const ended = channel.done.then((result): AgentResult => {
      if ((result.exitCode === REMOTE_INSTALLATION_MISSING_EXIT_CODE && result.stderr.trim() === REMOTE_INSTALLATION_MISSING_SENTINEL) ||
        (result.exitCode === REMOTE_SERVICE_MISSING_EXIT_CODE && result.stderr.trim() === REMOTE_SERVICE_MISSING_SENTINEL))
        throw new Error('PROXY_RUNTIME_MISSING');
      throw new Error(localized($r('app.string.settings_core_remote_management_channel_closed_88')));
    });
    let hello: AgentResult;
    try { hello = await Promise.race<AgentResult>([rpc.request('hello', { protocolVersion: 3, apiVersion: AGENT_API_VERSION }), ended]); }
    catch (error) {
      if ((error as AgentRemoteError).code !== 'CLIENT_API_MISMATCH') throw error as Error;
      hello = await Promise.race<AgentResult>([rpc.request('hello', { protocolVersion: 3, inspect: true }), ended]);
    }
    connection.capabilities = Array.isArray(hello.capabilities) ? hello.capabilities : [];
    const disconnected = (): void => { if (connection.channel === channel) this.closeConnection(connection); };
    channel.done.then(disconnected, disconnected);
    return hello;
  }
  async request(host: HostProfile, method: string, params: AgentParams, startIfNeeded: boolean = false): Promise<AgentResult> {
    try { return await this.perform(host, method, params, startIfNeeded); }
    catch (error) {
      const connection = this.connections.get(host.id);
      const interaction = connection?.interactionMessage;
      if (connection && !connection.ready) this.closeConnection(connection);
      if(interaction)throw new Error(interaction);
      throw error as Error;
    }
  }
  private async perform(host: HostProfile, method: string, params: AgentParams, startIfNeeded: boolean): Promise<AgentResult> {
    if (host.removed || this.closed) throw new Error(localized($r('app.string.settings_core_select_an_available_ssh_machine_92')));
    if (!host.credentialId) throw new Error(localized($r('app.string.settings_core_save_ssh_login_credentials_for_this_machine_first_93')));
    let connection = this.connections.get(host.id);
    if (connection && (connection.host.hostname !== host.hostname || connection.host.port !== host.port ||
      connection.host.username !== host.username || connection.host.credentialId !== host.credentialId)) {
      this.closeConnection(connection); this.connections.delete(host.id); connection = undefined;
    }
    if (!connection) { connection = new ProxyConnection(host); this.connections.set(host.id, connection); }
    const current = connection;
    if (!current.ready && !current.connecting) {
      const operation=Promise.resolve().then(async (): Promise<void> => {
      current.interactionMessage = '';
      const bootstrap = new RemoteBootstrap(this.context, (onData: (data: string) => void): SshExecChannel =>
        this.channel(current, onData), (message: string): void => this.progress(host.id, message), this.installations,
        undefined, (): boolean => this.closed || this.connections.get(host.id) !== current, this.purpose + '-' + host.id);
      const installation = await connectRemoteAgent(bootstrap, host, {
        readOnly: method === 'plugins.status' && !startIfNeeded,
        attach: (candidate: RemoteInstallation): Promise<AgentResult> => this.attach(current, candidate),
        request: (name: string, args: AgentParams): Promise<AgentResult> => {
          if (!current.rpc) throw new Error(localized($r('app.string.settings_core_remote_management_is_not_connected_94')));
          return current.rpc.request(name, args);
        },
        release: (): void => this.closeConnection(current),
        missing: (error: Error): boolean => error.message === 'PROXY_RUNTIME_MISSING',
        active: (): boolean => !this.closed && this.connections.get(host.id) === current,
        deferUpdate: this.updates ? (compatible: boolean): void => RemoteRuntimeUpdates.request(host, false, !compatible) : undefined,
        progress: (resource: Resource, phase?: string, status?: AgentRuntimeUpdateStatus): void => {
          this.progress(host.id, localized(resource));
          this.updateProgress?.((phase ?? 'preparing') as RuntimeUpdatePhase, status);
        }
      });
      if (!current.capabilities.includes(this.capability))
        throw new Error(localized($r('app.string.settings_core_the_remote_component_does_not_support_this_action_update_it__91')));
      if (!current.rpc || !current.channel)
        throw new Error(localized($r('app.string.settings_core_remote_management_is_not_connected_94')));
      current.ready = true;
      if (!installation.probeOnly) bootstrap.remember(host, installation);
      });
      current.connecting=operation;
      operation.finally(()=>{if(current.connecting===operation)current.connecting=undefined;}).catch(()=>{});
    }
    if(current.connecting)await current.connecting;
    if (!current.rpc || !current.ready) throw new Error(localized($r('app.string.settings_core_remote_management_is_not_connected_94')));
    if (startIfNeeded && this.updates && !current.capabilities.includes('plugins.network-proxy.revisions')) RemoteRuntimeUpdates.request(host);
    if (['plugins.configure','plugins.select','plugins.update'].includes(method) &&
      !current.capabilities.includes('plugins.network-proxy.revisions'))
      throw new Error(localized($r('app.string.settings_proxy_update_required')));
    return await current.rpc.request(method, params, 90000);
  }
  dispose(): void {
    this.closed = true; this.connections.forEach((connection: ProxyConnection) => this.closeConnection(connection));
    this.connections.clear();
    this.channels.forEach((channel: SshExecChannel) => channel.close()); this.channels.clear();
  }
}
