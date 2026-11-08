import { localized } from '../../shared/i18n/Localization';
import { rcp } from '@kit.RemoteCommunicationKit';
import { util, url } from '@kit.ArkTS';
import { validateSubscriptionUrl, MAX_NETWORK_PROXY_SUBSCRIPTION_BYTES } from './NetworkProxyModels';

interface SubscriptionRequestFailure { code?: number; }
class SubscriptionDownloadError extends Error {}
const MAX_REDIRECTS = 5;
const DOWNLOAD_TIMEOUT_MS = 45000;

function responseHeader(headers: rcp.ResponseHeaders, name: string): string {
  const keys = Object.keys(headers).filter((key: string): boolean => key.toLowerCase() === name);
  if (keys.length !== 1) return '';
  const value = headers[keys[0]];
  return typeof value === 'string' ? value : '';
}

function redirectAddress(current: string, location: string, origin: string): string {
  try {
    // Reject ambiguous URL syntax before the parser can normalize it away.
    if (!location || /[\s\\\u0000-\u001f\u007f#]/.test(location)) throw new Error('invalid');
    if (/^[a-z][a-z0-9+.-]*:/i.test(location)) validateSubscriptionUrl(location);
    else if (location.startsWith('//')) validateSubscriptionUrl('https:' + location);
    const next = url.URL.parseURL(location, current);
    validateSubscriptionUrl(next.href);
    if (next.origin !== origin) throw new Error('origin');
    return next.href;
  } catch (_) { throw new SubscriptionDownloadError(localized($r('app.string.settings_subscription_redirect_blocked'))); }
}

/** Follow only bounded same-origin HTTPS redirects; never forward subscription secrets to another origin. */
export async function fetchProxySubscription(address: string, proxy: rcp.ProxyConfiguration): Promise<string> {
  validateSubscriptionUrl(address);
  const initial = url.URL.parseURL(address);
  const session = rcp.createSession();
  const buffer = new Uint8Array(MAX_NETWORK_PROXY_SUBSCRIPTION_BYTES);
  const visited: string[] = [];
  const deadline = Date.now() + DOWNLOAD_TIMEOUT_MS;
  let current = initial.href;
  let received = 0; let tooLarge = false;
  try {
    for (let redirects = 0; ; redirects++) {
      if (visited.includes(current) || redirects > MAX_REDIRECTS)
        throw new SubscriptionDownloadError(localized($r('app.string.settings_subscription_redirect_limit')));
      visited.push(current);
      const remaining = deadline - Date.now();
      if (remaining <= 0) throw new SubscriptionDownloadError(localized($r('app.string.settings_subscription_download_timeout')));
      buffer.fill(0); received = 0;
      // Subscription services use the Clash client identity to return Mihomo YAML.
      const request = new rcp.Request(current, 'GET', { 'User-Agent': 'clash.meta', 'Accept': 'application/yaml, text/yaml, text/plain' },
        undefined, undefined, undefined, {
          proxy, security: { remoteValidation: 'system' },
          transfer: { autoRedirect: false, timeout: { connectMs: Math.min(15000, remaining), transferMs: remaining } },
          tracing: { verbose: false, httpEventsHandler: { onDataReceive: (data: ArrayBuffer): void => {
            if (tooLarge) return;
            if (received + data.byteLength > buffer.byteLength) { tooLarge = true; session.cancel(); return; }
            buffer.set(new Uint8Array(data), received); received += data.byteLength;
          } } }
        });
      const response = await session.fetch(request);
      if (tooLarge) throw new SubscriptionDownloadError(localized($r('app.string.settings_core_subscription_exceeds_512_kib_122')));
      if ([301, 302, 303, 307, 308].includes(response.statusCode)) {
        current = redirectAddress(current, responseHeader(response.headers, 'location'), initial.origin);
        continue;
      }
      if (response.statusCode !== 200)
        throw new SubscriptionDownloadError(localized($r('app.string.settings_subscription_http_status'), response.statusCode));
      // RCP omits response.body with onDataReceive. Decode once to preserve split UTF-8 characters.
      const content = new util.TextDecoder('utf-8', { fatal: true }).decodeToString(buffer.subarray(0, received));
      if (!content.trim()) throw new SubscriptionDownloadError(localized($r('app.string.settings_core_subscription_content_is_empty_125')));
      const contentType = responseHeader(response.headers, 'content-type').split(';')[0].trim().toLowerCase();
      if (contentType === 'text/html' || contentType === 'application/xhtml+xml' || /^\s*<(?:!doctype\s+html|html\b)/i.test(content))
        throw new SubscriptionDownloadError(localized($r('app.string.settings_subscription_html_response')));
      // Native/remote configuration validation must still succeed before persistence.
      return content;
    }
  } catch (error) {
    if (tooLarge) throw new SubscriptionDownloadError(localized($r('app.string.settings_core_subscription_exceeds_512_kib_122')));
    if (error instanceof SubscriptionDownloadError) throw error;
    const code = (error as SubscriptionRequestFailure)?.code;
    const detail = typeof code === 'number' && Number.isSafeInteger(code) ? localized($r('app.string.settings_subscription_network_code'), code) : '';
    throw new Error(localized($r('app.string.settings_subscription_download_failed'), detail));
  } finally { buffer.fill(0); session.close(); }
}
