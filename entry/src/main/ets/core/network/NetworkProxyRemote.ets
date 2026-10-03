import { common } from '@kit.AbilityKit';
import { HostProfile } from '../ssh/HostProfile';
import { SshExecChannel } from '../ssh/SshExecChannel';
import { SshConnectionState } from '../ssh/SshConnectionState';
import { nativeSshDataTransport } from '../ssh/SshCore';
import { KnownHostsStore } from '../ssh/KnownHostsStore';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { AgentRpcClient } from '../agent/AgentRpcClient';
import { AgentParams, AgentResult } from '../agent/AgentProtocol';
import { RemoteBootstrap, RemoteInstallation, REMOTE_INSTALLATION_MISSING_EXIT_CODE, REMOTE_INSTALLATION_MISSING_SENTINEL } from '../agent/RemoteBootstrap';
import { RemoteInstallationCache } from '../agent/RemoteInstallationCache';

class ProxyConnection {
  host: HostProfile;
  channel?: SshExecChannel;
  rpc?: AgentRpcClient;
  ready: boolean = false;
  connecting?: Promise<void>;
  interactionMessage: string = '';
  constructor(host: HostProfile) { this.host = { id: host.id, name: host.name, hostname: host.hostname,
    port: host.port, username: host.username, authentication: host.authentication, credentialId: host.credentialId, removed: host.removed }; }
}

/** Plugin management never creates an empty conversation or bypasses SSH host trust. */
export class NetworkProxyRemote {
  private context: common.UIAbilityContext;
  private connections: Map<string, ProxyConnection> = new Map<string, ProxyConnection>();
  private installations: RemoteInstallationCache;
  private trust: KnownHostsStore;
  private closed: boolean = false;
  private capability: string;
  private purpose: string;
  private progress: (targetId: string, message: string) => void;
  constructor(context: common.UIAbilityContext, progress: (targetId: string, message: string) => void, capability: string = 'plugins.configure', purpose: string = 'network-proxy') {
    this.capability = capability; this.purpose = purpose;
    this.context = context; this.installations = new RemoteInstallationCache(context);
    this.trust = new KnownHostsStore(context); this.progress = progress;
  }
  private channel(connection: ProxyConnection, onData: (data: string) => void): SshExecChannel {
    if (this.closed) throw new Error('App 已关闭');
    const channel = new SshExecChannel(nativeSshDataTransport(), this.trust, CredentialRuntime.connections(),
      (state: SshConnectionState): void => {
        if (state.requiresInteraction && (state.phase === 'verify' || state.phase === 'auth')) {
          connection.interactionMessage = '请先在工作台连接此机器，确认指纹并保存 SSH 凭据';
          this.progress(connection.host.id, connection.interactionMessage);
          channel.close();
        } else if (state.phase === 'error' || state.phase === 'closed') {
          // SshExecChannel publishes before settling ready/done. Closing here can
          // erase a short exec's exit code, including the missing-runtime sentinel.
          if (connection.channel === channel) connection.ready = false;
        }
      }, onData);
    return channel;
  }
  private closeConnection(connection: ProxyConnection): void {
    connection.ready = false;
    const rpc = connection.rpc; const channel = connection.channel;
    connection.rpc = undefined; connection.channel = undefined;
    rpc?.close(); channel?.close();
  }
  private async attach(connection: ProxyConnection, installation: RemoteInstallation, upgrade: boolean): Promise<void> {
    this.closeConnection(connection);
    const channel = this.channel(connection, (data: string): void => connection.rpc?.receive(data));
    connection.channel = channel;
    const rpc = new AgentRpcClient(channel, (): void => {}, (): void => {
      if (connection.rpc === rpc) { connection.ready = false; channel.close(); }
    });
    connection.rpc = rpc;
    await channel.open(connection.host, installation.command); await channel.ready;
    const ended = channel.done.then((result): AgentResult => {
      if (result.exitCode === REMOTE_INSTALLATION_MISSING_EXIT_CODE && result.stderr.trim() === REMOTE_INSTALLATION_MISSING_SENTINEL)
        throw new Error('PROXY_RUNTIME_MISSING');
      throw new Error('远端管理通道已关闭');
    });
    const hello = await Promise.race<AgentResult>([rpc.request('hello', { protocolVersion: 3 }), ended]);
    if (hello.protocolVersion !== 3) throw new Error('远端协议不兼容');
    if (hello.version !== installation.version || hello.runtimeSha256 !== installation.sha256) {
      if (!upgrade) throw new Error('远端组件升级未完成，请稍后重试');
      await rpc.request('server.shutdownIfIdle', {}); this.closeConnection(connection);
      await new Promise<void>((resolve) => setTimeout(resolve, 300));
      return await this.attach(connection, installation, false);
    }
    if (!hello.capabilities?.includes(this.capability)) throw new Error('远端组件不支持此操作，请更新后重试');
    connection.ready = true;
    const disconnected = (): void => { if (connection.channel === channel) this.closeConnection(connection); };
    channel.done.then(disconnected, disconnected);
  }
  async request(host: HostProfile, method: string, params: AgentParams): Promise<AgentResult> {
    try { return await this.perform(host, method, params); }
    catch (error) {
      const interaction=this.connections.get(host.id)?.interactionMessage;
      if(interaction)throw new Error(interaction);
      throw error as Error;
    }
  }
  private async perform(host: HostProfile, method: string, params: AgentParams): Promise<AgentResult> {
    if (host.removed || this.closed) throw new Error('请选择可用的 SSH 机器');
    if (!host.credentialId) throw new Error('请先为此机器保存 SSH 登录凭据');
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
        undefined, (): boolean => this.closed, this.purpose + '-' + host.id);
      let installation = await bootstrap.cached(host);
      if (installation) {
        try { await this.attach(current, installation, true); }
        catch (error) {
          this.closeConnection(current);
          if ((error as Error).message !== 'PROXY_RUNTIME_MISSING') throw new Error((error as Error).message);
          bootstrap.invalidate(host); installation = undefined;
        }
      }
      if (!installation) {
        installation = await bootstrap.prepare(host);
        await this.attach(current, installation, true);
      }
      bootstrap.remember(host, installation);
      });
      current.connecting=operation;
      operation.finally(()=>{if(current.connecting===operation)current.connecting=undefined;}).catch(()=>{});
    }
    if(current.connecting)await current.connecting;
    if (!current.rpc || !current.ready) throw new Error('远端管理尚未连接');
    return await current.rpc.request(method, params, 90000);
  }
  dispose(): void {
    this.closed = true; this.connections.forEach((connection: ProxyConnection) => this.closeConnection(connection));
    this.connections.clear();
  }
}
