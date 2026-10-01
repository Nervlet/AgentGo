import { rcp } from '@kit.RemoteCommunicationKit';
import { util } from '@kit.ArkTS';
import { AgentAccountInfo } from '../AgentAccount';
import { AgentCredential } from '../AgentProtocol';
import { LocalAgentPacket, LocalAgentCommand } from './LocalAgentProtocol';
import { modelRequestAllowed } from './LocalModelPolicy';
import { localCredentialReference } from './LocalCredentialReference';
import { NetworkProxyRuntime, NetworkProxyLease } from '../../network/NetworkProxyRuntime';
interface ChatGptInferenceBody { model?: string; store?: boolean; stream?: boolean; }
interface ModelServiceError { message?: string; }
interface ModelServiceErrorBody { error?: ModelServiceError | string; message?: string; }
class NativeTransfer { session: rcp.Session; taskId: string; runId: string;
  constructor(session: rcp.Session, taskId: string, runId: string) { this.session = session; this.taskId = taskId; this.runId = runId; } }
export class LocalAgentHttp {
  private transfers: Map<string, NativeTransfer> = new Map<string, NativeTransfer>();
  cancel(id: string): void { const transfer = this.transfers.get(id); if (transfer) { this.transfers.delete(id); transfer.session.cancel(); transfer.session.close(); } }
  cancelRun(runId: string): void { this.transfers.forEach((transfer: NativeTransfer, id: string) => { if (transfer.runId === runId) this.cancel(id); }); }
  private errorMessage(status: number, body: Uint8Array, key: string, token: string, codex: boolean): string {
    let detail = '';
    try {
      const value = JSON.parse(new util.TextDecoder('utf-8').decodeToString(body)) as ModelServiceErrorBody;
      if (value && typeof value === 'object') {
        if (typeof value.error === 'string') detail = value.error;
        else if (value.error && typeof value.error.message === 'string') detail = value.error.message;
        else if (typeof value.message === 'string') detail = value.message;
      }
    } catch (_) {}
    if (key) detail = detail.split(key).join('[redacted]');
    if (token) detail = detail.split(token).join('[redacted]');
    detail = detail.replace(/Bearer\s+[^\s"',}]+/gi, 'Bearer [redacted]')
      .replace(/(?:sk-|sk_)[A-Za-z0-9_-]{8,}/g, '[redacted]')
      .replace(/https?:\/\/[^\s<>"']+/gi, '[URL]')
      .replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 500);
    return '模型服务返回 HTTP ' + status + (detail ? '：' + detail : codex ?
      '，请检查 ChatGPT 登录状态、可用额度和网络' : '，请检查 API Key、额度和服务地址');
  }
  async request(packet: LocalAgentPacket, account: AgentAccountInfo, credential: AgentCredential, send: (value: LocalAgentCommand) => void): Promise<void> {
    const taskId = packet.taskId ?? ''; const runId = packet.runId ?? ''; const id = packet.id ?? '';
    let key = credential.apiKey;
    const codex = account.provider === 'openai-codex';
    if (codex && (credential.authType !== 'oauth' || !credential.accountId || credential.accountId !== account.oauth?.accountId ||
      !credential.expiresAt || credential.expiresAt <= Date.now())) throw new Error('Codex 登录已失效，请重新登录');
    const token = localCredentialReference(runId, codex ? credential.accountId : undefined);
    let body = packet.body;
    if (account.provider === 'openai' && account.authType === 'oauth') {
      if (credential.authType !== 'oauth' || credential.accountId !== account.oauth?.accountId || !credential.expiresAt || credential.expiresAt <= Date.now() || packet.method !== 'POST')
        throw new Error('ChatGPT 登录已失效，请重新登录');
      let payload: ChatGptInferenceBody;
      try { payload = JSON.parse(body ?? '') as ChatGptInferenceBody; } catch (_) { throw new Error('ChatGPT 请求无效'); }
      if (!payload || !payload.model || !account.oauth?.models?.includes(payload.model)) throw new Error('当前 ChatGPT 账号不可使用此模型');
      payload.store = false; payload.stream = true; body = JSON.stringify(payload);
    }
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
    const errorBody = new Uint8Array(16384); let errorBytes = 0;
    const start = (complete: boolean = false): void => {
      if (sentHeaders || status < 200 || !active()) return;
      // Proxy CONNECT and informational headers can precede the actual response.
      // Stream SSE only when its body arrives; defer other responses to final status.
      if (!complete && (status >= 300 || !/^text\/event-stream(?:;|$)/i.test(responseHeaders['content-type'] ?? ''))) return;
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
    const request = new rcp.Request(address, packet.method === 'GET' ? 'GET' : 'POST', headers, body || undefined, undefined, undefined, {
      proxy: lease.proxy,
      transfer: { autoRedirect: false, timeout: { connectMs: 20000, transferMs: 180000 } },
      tracing: { verbose: false, httpEventsHandler: {
        onStatusCodeReceive: (code: number): void => { status = code; },
        onHeaderReceive: (values: rcp.ResponseHeaders): void => {
          responseHeaders = {}; Object.keys(values).forEach((name: string) => {
            if (['content-type', 'retry-after', 'x-request-id'].includes(name.toLowerCase())) responseHeaders[name.toLowerCase()] = String(values[name]);
          });
        },
        onDataReceive: (chunk: ArrayBuffer): void => {
          if (!active()) return;
          received += chunk.byteLength;
          const sample = new Uint8Array(chunk).subarray(0, errorBody.length - errorBytes);
          errorBody.set(sample, errorBytes); errorBytes += sample.length;
          if (received > 16 * 1024 * 1024) { this.cancel(id); send({ kind: 'http.error', taskId, runId, id, error: '模型响应超过大小限制' }); return; }
          if (status >= 300) return;
          const data = base64.encodeToStringSync(new Uint8Array(chunk));
          start(); if (sentHeaders) send({ kind: 'http.chunk', taskId, runId, id, data }); else buffered.push(data);
        }
      } }
    });
      const response = await session.fetch(request);
      if (!active()) return;
      status = response.statusCode;
      if (status >= 300) {
        const message = this.errorMessage(status, errorBody.subarray(0, errorBytes), key, token, codex);
        if (sentHeaders) { send({ kind: 'http.error', taskId, runId, id, error: message }); return; }
        start(true);
        send({ kind: 'http.chunk', taskId, runId, id, data: base64.encodeToStringSync(new util.TextEncoder().encodeInto(message)) });
      } else start(true);
      send({ kind: 'http.end', taskId, runId, id });
    } catch (_) {
      if (active()) send({ kind: 'http.error', taskId, runId, id, error: proxyReady ?
        '手机无法连接模型服务，请检查网络、代理和服务地址' : '本机代理准备失败，请在设置中检查网络代理配置' });
    } finally { lease?.release(); key = ''; if (active()) { this.transfers.delete(id); session.close(); } }
  }
}
