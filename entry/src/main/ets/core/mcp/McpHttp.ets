import { rcp } from '@kit.RemoteCommunicationKit';
import { util } from '@kit.ArkTS';
import { LocalAgentPacket, LocalAgentCommand } from '../agent/local/LocalAgentProtocol';
import { McpService } from './McpService';
import { NetworkProxyRuntime, NetworkProxyLease } from '../network/NetworkProxyRuntime';

/** Native transport with a fixed configured endpoint and native-only bearer token. */
export class McpHttp {
  private transfers: Map<string, rcp.Session> = new Map<string, rcp.Session>();
  cancel(id: string): void { const session = this.transfers.get(id); if (session) { this.transfers.delete(id); session.cancel(); session.close(); } }
  cancelRun(runId: string): void { Array.from(this.transfers.keys()).forEach((id: string) => { if (id.startsWith(runId + '-http-mcp-')) this.cancel(id); }); }
  async request(packet: LocalAgentPacket, send: (command: LocalAgentCommand) => void, allowed: () => boolean): Promise<void> {
    const id = packet.id ?? ''; const runId = packet.runId ?? ''; const taskId = packet.taskId ?? '';
    if (!id.startsWith(runId + '-http-mcp-') || this.transfers.has(id) || this.transfers.size >= 12 || !packet.serverId) throw new Error('MCP 请求无效');
    const session = rcp.createSession(); this.transfers.set(id, session);
    const active = (): boolean => this.transfers.get(id) === session && allowed();
    let lease: NetworkProxyLease | undefined;
    try {
      const server = await McpService.manager().connection(packet.serverId);
      if (!active()) return;
      if (packet.url !== server.url || packet.expectedRevision !== server.revision || !['POST', 'GET', 'DELETE'].includes(packet.method ?? '') || (packet.body?.length ?? 0) > 1024 * 1024)
        throw new Error('MCP 配置已变更或请求地址不匹配，请重新发起任务');
      const headers: Record<string, string> = {};
      const supplied = packet.headers ?? {};
      Object.keys(supplied).forEach((name: string) => {
        if (!['accept', 'content-type', 'mcp-session-id', 'mcp-protocol-version', 'last-event-id'].includes(name.toLowerCase()) || /[\r\n]/.test(supplied[name])) return;
        headers[name] = supplied[name];
      });
      if (server.token) headers['Authorization'] = 'Bearer ' + server.token;
      server.token = '';
      lease = await NetworkProxyRuntime.acquireLocal(); if (!active()) return;
      let status = 0, started = false, total = 0;
      let responseHeaders: Record<string, string> = {};
      const buffered: string[] = []; const base64 = new util.Base64Helper();
      const start = (complete: boolean = false): void => {
        if (started || status < 200) return; started = true;
        if (!complete && !/^text\/event-stream(?:;|$)/i.test(responseHeaders['content-type'] ?? '')) { started = false; return; }
        send({ kind: 'http.headers', taskId, runId, id, status, headers: responseHeaders });
        buffered.forEach((data: string) => send({ kind: 'http.chunk', taskId, runId, id, data })); buffered.length = 0;
      };
      const response = await session.fetch(new rcp.Request(server.url, packet.method!, headers, packet.body || undefined, undefined, undefined, {
        proxy: lease.proxy, transfer: { autoRedirect: false, timeout: { connectMs: 15000, transferMs: 65000 } },
        tracing: { verbose: false, httpEventsHandler: {
          onStatusCodeReceive: (code: number): void => { status = code; },
          onHeaderReceive: (values: rcp.ResponseHeaders): void => {
            responseHeaders = {};
            Object.keys(values).forEach((name: string) => {
              if (['content-type', 'mcp-session-id', 'mcp-protocol-version', 'retry-after'].includes(name.toLowerCase())) responseHeaders[name.toLowerCase()] = String(values[name]);
            });
          },
          onDataReceive: (data: ArrayBuffer): void => {
            if (!active()) return; total += data.byteLength;
            if (total > 2 * 1024 * 1024) { this.cancel(id); send({ kind: 'http.error', taskId, runId, id, error: 'MCP 响应超过 2 MB，请缩小查询范围' }); return; }
            // Do not expose redirects or authentication error bodies, which may echo credentials.
            if (status >= 300) return;
            const encoded = base64.encodeToStringSync(new Uint8Array(data));
            if (status >= 200) start();
            if (started) send({ kind: 'http.chunk', taskId, runId, id, data: encoded }); else buffered.push(encoded);
          }
        } }
      }));
      if (!active()) return;
      status = response.statusCode;
      if (status >= 300 && status !== 405) throw new Error(status === 401 || status === 403 ? 'MCP 授权失败，请在 MCP 设置中检查访问令牌' : 'MCP 服务返回 HTTP ' + status);
      start(true); send({ kind: 'http.end', taskId, runId, id });
    } catch (error) {
      if (active()) send({ kind: 'http.error', taskId, runId, id, error: (error as Error).message.startsWith('MCP') ? (error as Error).message : 'MCP 连接失败，请检查服务地址和网络' });
    } finally { lease?.release(); if (this.transfers.get(id) === session) { this.transfers.delete(id); session.close(); } }
  }
}
