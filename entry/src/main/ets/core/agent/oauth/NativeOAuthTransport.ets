import { localized } from '../../../shared/i18n/Localization';
import { ChatGptTransport } from './ChatGptOAuth';
import { rcp } from '@kit.RemoteCommunicationKit';
import { util } from '@kit.ArkTS';
import { NetworkProxyRuntime, NetworkProxyLease } from '../../network/NetworkProxyRuntime';
import { OAuthTransport, OAuthTransportError, OAuthResponse, OAuthCancellation, CODEX_USER_CODE_URL, CODEX_DEVICE_TOKEN_URL, CODEX_TOKEN_URL } from './CodexOAuth';

interface NativeRequestFailure { code?: number; }

/** Native-only OAuth transport: fixed HTTPS destinations, no redirects, no verbose tracing. */
export class NativeOAuthTransport implements ChatGptTransport {
  async post(url: string, body: string, form: boolean, cancellation: OAuthCancellation): Promise<OAuthResponse> {
    if (![CODEX_USER_CODE_URL, CODEX_DEVICE_TOKEN_URL, CODEX_TOKEN_URL, 'https://auth.openai.com/api/accounts/oauth/token'].includes(url) || body.length > 100000)
      throw new Error(localized($r('app.string.agent_invalid_sign_in_request_490')));
    return this.request(url, 'POST', body, form, cancellation);
  }
  async get(url: string, cancellation: OAuthCancellation, access?: string): Promise<OAuthResponse> {
    if (!['https://auth.openai.com/.well-known/jwks.json', 'https://api.openai.com/v1/models'].includes(url) ||
      (access && url !== 'https://api.openai.com/v1/models')) throw new Error(localized($r('app.string.agent_invalid_sign_in_request_490')));
    return this.request(url, 'GET', '', false, cancellation, access);
  }
  private async request(url: string, method: string, body: string, form: boolean, cancellation: OAuthCancellation, access?: string): Promise<OAuthResponse> {
    cancellation.check();
    let lease: NetworkProxyLease | undefined = undefined;
    const session = rcp.createSession(); let oversized = false; let bytes = 0;
    const buffer = new Uint8Array(128 * 1024);
    const unsubscribe = cancellation.subscribe((): void => { session.cancel(); });
    try {
      lease = await NetworkProxyRuntime.acquireLocal(); cancellation.check();
      const headers: Record<string, string> = { 'Content-Type': form ? 'application/x-www-form-urlencoded' : 'application/json',
        'Accept': 'application/json' };
      if (access) headers['Authorization'] = 'Bearer ' + access;
      const request = new rcp.Request(url, method, headers, body || undefined, undefined, undefined, {
        proxy: lease.proxy, transfer: { autoRedirect: false, timeout: { connectMs: 15000, transferMs: 30000 } },
        tracing: { verbose: false, httpEventsHandler: { onDataReceive: (chunk: ArrayBuffer): void => {
          if (oversized) return;
          if (bytes + chunk.byteLength > buffer.byteLength) { oversized = true; session.cancel(); return; }
          buffer.set(new Uint8Array(chunk), bytes); bytes += chunk.byteLength;
        } } }
      });
      const response = await session.fetch(request); cancellation.check();
      // A streaming RCP response has no body on the response object.
      const text = new util.TextDecoder('utf-8', { fatal: true }).decodeToString(buffer.subarray(0, bytes));
      if (oversized || new util.TextEncoder().encodeInto(text).length > 128 * 1024 ||
        (response.statusCode >= 300 && response.statusCode < 400)) throw new Error('invalid response');
      return { status: response.statusCode, body: text };
    } catch (error) {
      const code = (error as NativeRequestFailure)?.code;
      const detail = typeof code === 'number' && Number.isSafeInteger(code) ? localized($r('app.string.agent_network_error_code'), code) : '';
      throw new OAuthTransportError(cancellation.cancelled ? localized($r('app.string.agent_sign_in_canceled_41')) : localized($r('app.string.agent_oauth_connection_failed'), detail));
    }
    finally { buffer.fill(0); body = ''; unsubscribe(); lease?.release(); session.close(); }
  }
}
