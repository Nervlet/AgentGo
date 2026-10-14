import { localized } from '../../../shared/i18n/Localization';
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
    return detail ? localized($r('app.string.agent_http_error_detail'), status, detail) :
      localized(codex ? $r('app.string.agent_http_error_chatgpt') : $r('app.string.agent_http_error_api_key'), status);
  }
  async request(packet: LocalAgentPacket, account: AgentAccountInfo, credential: AgentCredential, send: (value: LocalAgentCommand) => void): Promise<void> {
    const taskId = packet.taskId ?? ''; const runId = packet.runId ?? ''; const id = packet.id ?? '';
    let key = credential.apiKey;
    const codex = account.provider === 'openai-codex';
    if (codex && (credential.authType !== 'oauth' || !credential.accountId || credential.accountId !== account.oauth?.accountId ||
      !credential.expiresAt || credential.expiresAt <= Date.now())) throw new Error(localized($r('app.string.agent_codex_authorization_is_no_longer_valid_sign_in_again_341')));
    const token = localCredentialReference(runId, codex ? credential.accountId : undefined);
    let body = packet.body;
    if (account.provider === 'openai' && account.authType === 'oauth') {
      if (credential.authType !== 'oauth' || credential.accountId !== account.oauth?.accountId || !credential.expiresAt || credential.expiresAt <= Date.now() || packet.method !== 'POST')
        throw new Error(localized($r('app.string.agent_chatgpt_authorization_is_no_longer_valid_sign_in_again_342')));
      let payload: ChatGptInferenceBody;
      try { payload = JSON.parse(body ?? '') as ChatGptInferenceBody; } catch (_) { throw new Error(localized($r('app.string.agent_invalid_chatgpt_request_343'))); }
      if (!payload || !payload.model || !account.oauth?.models?.includes(payload.model)) throw new Error(localized($r('app.string.agent_this_chatgpt_account_cannot_use_the_selected_model_344')));
      payload.store = false; payload.stream = true; body = JSON.stringify(payload);
    }
    let address = packet.url ?? ''; const headers: Record<string, string> = {};
    if (!id || this.transfers.has(id) || this.transfers.size >= 12 || !modelRequestAllowed(address, account) ||
      !['POST', 'GET'].includes(packet.method ?? '') || (packet.body?.length ?? 0) > 8 * 1024 * 1024) throw new Error(localized($r('app.string.agent_model_request_does_not_match_the_service_configuration_345')));
    let credentialPresent = !codex && address.includes(token);
    const requestHeaders: Record<string, string> = packet.headers ?? {};
    Object.keys(requestHeaders).forEach((name: string) => {
      const value = requestHeaders[name];
      if (typeof value !== 'string' || /[\r\n]/.test(name + value)) throw new Error(localized($r('app.string.agent_invalid_model_request_headers_346')));
      if (codex) {
        if (name.toLowerCase() === 'authorization') {
          if (value !== 'Bearer ' + token) throw new Error(localized($r('app.string.agent_invalid_session_credential_reference_in_codex_request_347')));
          credentialPresent = true; headers['Authorization'] = 'Bearer ' + key; return;
        }
        if (name.toLowerCase() === 'chatgpt-account-id') {
          if (value !== credential.accountId) throw new Error(localized($r('app.string.agent_the_account_for_this_codex_request_changed_send_again_348')));
          return;
        }
        if (value.includes(token)) throw new Error(localized($r('app.string.agent_codex_credential_references_can_only_be_used_in_authorization_349')));
      }
      if (value.includes(token)) credentialPresent = true;
      if (!['host', 'cookie', 'content-length', 'connection', 'origin', 'referer'].includes(name.toLowerCase())) headers[name] = value.split(token).join(key);
    });
    if (!credentialPresent) throw new Error(localized($r('app.string.agent_model_request_is_missing_a_credential_reference_350')));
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
          if (received > 16 * 1024 * 1024) { this.cancel(id); send({ kind: 'http.error', taskId, runId, id, error: localized($r('app.string.agent_model_response_exceeds_the_size_limit_351')) }); return; }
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
        localized($r('app.string.agent_cannot_connect_to_the_model_service_from_this_phone_352')) : localized($r('app.string.agent_local_proxy_setup_failed_check_network_proxy_configuration_in_353')) });
    } finally { lease?.release(); key = ''; if (active()) { this.transfers.delete(id); session.close(); } }
  }
}
