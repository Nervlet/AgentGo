import { SshTransport, SshSnapshot } from './SshTransport';
import { SshDataTransport, SshDataSnapshot } from './SshDataTransport';

export interface TunnelOptions { hostname: string; clientId: string; clientSecret: string; caDirectory: string; }
export interface SshForwardOptions { direction: string; bindAddress: string; listenPort: number; targetHost: string; targetPort: number; }
export interface TunnelNative extends SshTransport, SshDataTransport {
  createDownload(hostname: string, port: number, path: string): number;
  createTextFile(hostname: string, port: number, directory: string): number;
  createForward(hostname: string, port: number, direction: string, bindAddress: string, listenPort: number, targetHost: string, targetPort: number,
    tunnelHostname?: string, clientId?: string, clientSecret?: string, caDirectory?: string): number;
  createTunnel(hostname: string, port: number, target: string, mode: number, permissions: number, resumeOffset: number,
    tunnelHostname: string, clientId: string, clientSecret: string, caDirectory: string): number;
}
export type TunnelResolver = (hostId: string) => Promise<TunnelOptions | undefined>;
class RoutedConnection {
  nativeId: number = 0;
  error: string = '';
  columns: number = 80;
  rows: number = 24;
}
/** Async encrypted configuration in front of the existing synchronous SSH interface.
 * Native sessions are never restarted or silently rerouted after a tunnel failure.
 */
export class RoutedSshTransport implements SshTransport, SshDataTransport {
  private native: TunnelNative;
  private resolve: TunnelResolver;
  private connections: Map<number, RoutedConnection> = new Map<number, RoutedConnection>();
  private next: number = 1;
  constructor(native: TunnelNative, resolve: TunnelResolver) { this.native = native; this.resolve = resolve; }
  create(hostname: string, port: number, directory: string, hostId?: string): number {
    return this.start(hostname, port, directory, 0, 384, 0, hostId);
  }
  createExec(hostname: string, port: number, command: string, hostId?: string): number {
    return this.start(hostname, port, command, 1, 384, 0, hostId);
  }
  createUpload(hostname: string, port: number, path: string, mode: number, offset: number = 0, hostId?: string): number {
    return this.start(hostname, port, path, 2, mode, offset, hostId);
  }
  createDownload(hostname: string, port: number, path: string, hostId?: string): number {
    return this.start(hostname, port, path, 4, 384, 0, hostId);
  }
  createTextFile(hostname: string, port: number, directory: string, hostId?: string): number {
    return this.start(hostname, port, directory, 5, 384, 0, hostId);
  }
  createForward(hostname: string, port: number, rule: SshForwardOptions, hostId?: string): number {
    const copy: SshForwardOptions = { direction: rule.direction, bindAddress: rule.bindAddress, listenPort: rule.listenPort,
      targetHost: rule.targetHost, targetPort: rule.targetPort };
    return this.start(hostname, port, '', 3, 384, 0, hostId, copy);
  }
  private start(hostname: string, port: number, target: string, mode: number, permissions: number, offset: number, hostId?: string,
    forward?: SshForwardOptions): number {
    if (this.connections.size >= 16) return 0;
    const id = this.next++; const connection = new RoutedConnection(); this.connections.set(id, connection);
    this.open(id, connection, hostname, port, target, mode, permissions, offset, hostId, forward); return id;
  }
  private async open(id: number, connection: RoutedConnection, hostname: string, port: number, target: string,
    mode: number, permissions: number, offset: number, hostId?: string, forward?: SshForwardOptions): Promise<void> {
    let route: TunnelOptions | undefined;
    try {
      route = hostId ? await this.resolve(hostId) : undefined;
      if (this.connections.get(id) !== connection) return;
      const handle = forward ? this.openForward(hostname, port, forward, route) : route ? this.native.createTunnel(hostname, port, target, mode, permissions, offset,
        route.hostname, route.clientId, route.clientSecret, route.caDirectory) :
        mode === 0 ? this.native.create(hostname, port, target) : mode === 1 ? this.native.createExec(hostname, port, target) :
          mode === 4 ? this.native.createDownload(hostname, port, target) : mode === 5 ? this.native.createTextFile(hostname, port, target) :
            this.native.createUpload(hostname, port, target, permissions, offset);
      if (!handle) throw new Error('无法创建 SSH 会话，请关闭不使用的连接后重试');
      connection.nativeId = handle;
      if (mode === 0) this.native.resize(handle, connection.columns, connection.rows);
    } catch (_) {
      // Platform/crypto errors can contain sensitive paths or arguments; never echo them.
      if (connection.nativeId) { this.native.close(connection.nativeId); connection.nativeId = 0; }
      connection.error = 'SSH 连接初始化失败，请检查 Cloudflare 插件配置、凭据访问状态或连接数量；未回退直连';
    } finally { if (route) { route.clientId = ''; route.clientSecret = ''; } }
  }
  private openForward(hostname: string, port: number, rule: SshForwardOptions, route?: TunnelOptions): number {
    return route ? this.native.createForward(hostname, port, rule.direction, rule.bindAddress, rule.listenPort, rule.targetHost, rule.targetPort,
      route.hostname, route.clientId, route.clientSecret, route.caDirectory) :
      this.native.createForward(hostname, port, rule.direction, rule.bindAddress, rule.listenPort, rule.targetHost, rule.targetPort);
  }
  private handle(id: number): number { return this.connections.get(id)?.nativeId ?? 0; }
  poll(id: number): SshSnapshot {
    const value = this.connections.get(id);
    if (value?.nativeId) return this.native.poll(value.nativeId);
    return { phase: !value ? 'closed' : value.error ? 'error' : 'connecting', message: !value ? '已断开' : value.error || '正在准备 SSH 连接通路',
      fingerprint: '', keyType: '', output: '' };
  }
  pollData(id: number): SshDataSnapshot {
    const handle = this.handle(id); if (handle) return this.native.pollData(handle);
    const value = this.poll(id);
    return { phase: value.phase, message: value.message, fingerprint: '', keyType: '', stdoutBase64: '', stderrBase64: '', exitCode: -1, bytesTransferred: 0 };
  }
  trust(id: number, fingerprint: string): boolean { const handle = this.handle(id); return !!handle && this.native.trust(handle, fingerprint); }
  authenticate(id: number, username: string, kind: string, secret: string, passphrase: string): boolean {
    const handle = this.handle(id); return !!handle && this.native.authenticate(handle, username, kind, secret, passphrase);
  }
  write(id: number, data: string): boolean { const handle = this.handle(id); return !!handle && this.native.write(handle, data); }
  writeBytes(id: number, data: ArrayBuffer): boolean { const handle = this.handle(id); return !!handle && this.native.writeBytes(handle, data); }
  finishInput(id: number): boolean { const handle = this.handle(id); return !!handle && this.native.finishInput(handle); }
  resize(id: number, columns: number, rows: number): boolean {
    const value = this.connections.get(id); if (!value) return false;
    value.columns = columns; value.rows = rows;
    return value.nativeId ? this.native.resize(value.nativeId, columns, rows) : true;
  }
  close(id: number): boolean {
    const handle = this.handle(id); this.connections.delete(id);
    if (handle) this.native.close(handle); return true;
  }
}
