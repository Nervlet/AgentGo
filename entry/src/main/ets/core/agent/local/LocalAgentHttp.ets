import { rcp } from '@kit.RemoteCommunicationKit';
import { util } from '@kit.ArkTS';
import { AgentAccountInfo } from '../AgentAccount';
import { AgentCredential } from '../AgentProtocol';
import { LocalAgentPacket, LocalAgentCommand } from './LocalAgentProtocol';
import { modelRequestAllowed } from './LocalModelPolicy';
import { localCredentialReference } from './LocalCredentialReference';
import { NetworkProxyRuntime, NetworkProxyLease } from '../../network/NetworkProxyRuntime';
class NativeTransfer { session: rcp.Session; taskId: string; runId: string;
  constructor(session: rcp.Session, taskId: string, runId: string) { this.session = session; this.taskId = taskId; this.runId = runId; } }
export class LocalAgentHttp {
  private transfers: Map<string, NativeTransfer> = new Map<string, NativeTransfer>();
  cancel(id: string): void { const transfer = this.transfers.get(id); if (transfer) { this.transfers.delete(id); transfer.session.cancel(); transfer.session.close(); } }
  cancelRun(runId: string): void { this.transfers.forEach((transfer: NativeTransfer, id: string) => { if (transfer.runId === runId) this.cancel(id); }); }
  async request(packet: LocalAgentPacket, account: AgentAccountInfo, credential: AgentCredential, send: (value: LocalAgentCommand) => void): Promise<void> {
    const taskId = packet.taskId ?? ''; const runId = packet.runId ?? ''; const id = packet.id ?? '';
    let key = credential.apiKey;
    const codex = account.provider === 'openai-codex';
    if (codex && (credential.authType !== 'oauth' || !credential.accountId || credential.accountId !== account.oauth?.accountId ||
      !credential.expiresAt || credential.expiresAt <= Date.now())) throw new Error('Codex 登录已失效，请重新登录');
    const token = localCredentialReference(runId, codex ? credential.accountId : undefined);
    let address = packet.url ?? ''; const headers: Record<string, string> = {};
    if (!id || this.transfers.has(id) || this.transfers.size >= 12 || !modelRequestAllowed(address, account) ||
      !['POST', 'GET'].includes(packet.method ?? '') || (packet.body?.length ?? 0) > 8 * 1024 * 1024) throw new Error('模型请求不符合当前服务配置');
    let credentialPresent = !codex && address.includes(token);
    const requestHeaders: Record<string, string> = packet.headers ?? {};
    Object.keys(requestHeaders).forEach((name: string) => {
      const value = requestHeaders[name];
      if (typeof value !== 'string' || /[\r\n]/.test(name + value)) throw new Error('模型请求头无效');
      if (codex) {
        if (name.toLowerCase() === 'authorization') {
          if (value !== 'Bearer ' + token) throw new Error('Codex 请求的会话凭据引用无效');
          credentialPresent = true; headers['Authorization'] = 'Bearer ' + key; return;
        }
        if (name.toLowerCase() === 'chatgpt-account-id') {
          if (value !== credential.accountId) throw new Error('Codex 请求的账号已改变，请重新发送');
          return;
        }
        if (value.includes(token)) throw new Error('Codex 凭据引用只能用于授权请求头');
      }
      if (value.includes(token)) credentialPresent = true;
      if (!['host', 'cookie', 'content-length', 'connection', 'origin', 'referer'].includes(name.toLowerCase())) headers[name] = value.split(token).join(key);
    });
    if (!credentialPresent) throw new Error('模型请求缺少凭据引用');
    if (codex) headers['chatgpt-account-id'] = credential.accountId!;
    else address = address.split(token).join(encodeURIComponent(key));
    const session = rcp.createSession(); const transfer = new NativeTransfer(session, taskId, runId); this.transfers.set(id, transfer);
    const active = (): boolean => this.transfers.get(id) === transfer;
    let status = 0; let responseHeaders: Record<string, string> = {}; let sentHeaders = false;
    let received = 0; const buffered: string[] = []; const base64 = new util.Base64Helper();
    const start = (): void => {
      if (sentHeaders || status < 200 || !active()) return;
      sentHeaders = true; send({ kind: 'http.headers', taskId, runId, id, status, headers: responseHeaders });
      if (status < 300) buffered.forEach((data: string) => send({ kind: 'http.chunk', taskId, runId, id, data }));
      buffered.length = 0;
    };
    let lease: NetworkProxyLease | undefined = undefined;
    let proxyReady = false;
    try {
    lease = await NetworkProxyRuntime.acquireLocal();
    proxyReady = true;
    if (!active()) return;
    const request = new rcp.Request(address, packet.method === 'GET' ? 'GET' : 'POST', headers, packet.body || undefined, undefined, undefined, {
      proxy: lease.proxy,
      transfer: { autoRedirect: false, timeout: { connectMs: 20000, transferMs: 180000 } },
      tracing: { verbose: false, httpEventsHandler: {
        onStatusCodeReceive: (code: number): void => { status = code; },
        onHeaderReceive: (values: rcp.ResponseHeaders): void => {
          responseHeaders = {}; Object.keys(values).forEach((name: string) => {
            if (['content-type', 'retry-after', 'x-request-id'].includes(name.toLowerCase())) responseHeaders[name] = String(values[name]);
          }); start();
        },
        onDataReceive: (chunk: ArrayBuffer): void => {
          if (!active()) return;
          received += chunk.byteLength;
          if (received > 16 * 1024 * 1024) { this.cancel(id); send({ kind: 'http.error', taskId, runId, id, error: '模型响应超过大小限制' }); return; }
          if (status >= 300) return;
          const data = base64.encodeToStringSync(new Uint8Array(chunk));
          start(); if (sentHeaders) send({ kind: 'http.chunk', taskId, runId, id, data }); else buffered.push(data);
        }
      } }
    });
      const response = await session.fetch(request);
      if (!active()) return;
      status = response.statusCode; start();
      if (status >= 300) {
        const message = '模型服务返回 HTTP ' + status + (codex ? '，请检查 ChatGPT 登录状态、可用额度和网络' : '，请检查 API Key、额度和服务地址');
        send({ kind: 'http.chunk', taskId, runId, id, data: base64.encodeToStringSync(new util.TextEncoder().encodeInto(message)) });
      }
      send({ kind: 'http.end', taskId, runId, id });
    } catch (_) {
      if (active()) send({ kind: 'http.error', taskId, runId, id, error: proxyReady ?
        '手机无法连接模型服务，请检查网络、代理和服务地址' : '本机代理准备失败，请在设置中检查网络代理配置' });
    } finally { lease?.release(); key = ''; if (active()) { this.transfers.delete(id); session.close(); } }
  }
}
