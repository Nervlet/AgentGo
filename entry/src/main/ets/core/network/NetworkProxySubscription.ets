import { localized } from '../../shared/i18n/Localization';
import { rcp } from '@kit.RemoteCommunicationKit';
import { util } from '@kit.ArkTS';

interface SubscriptionRequestFailure { code?: number; }

/** Subscription traffic never enters ArkWeb; redirects cannot forward a secret URL. */
export async function fetchProxySubscription(address: string, proxy: rcp.ProxyConfiguration): Promise<string> {
  const session = rcp.createSession();
  let received = 0; let tooLarge = false;
  const buffer = new Uint8Array(512 * 1024);
  try {
  // Subscription services use the Clash client identity to return Mihomo YAML.
  const request = new rcp.Request(address, 'GET', { 'User-Agent': 'clash.meta', 'Accept': 'application/yaml, text/yaml, text/plain' },
    undefined, undefined, undefined, {
      proxy, transfer: { autoRedirect: false, timeout: { connectMs: 15000, transferMs: 45000 } },
      tracing: { verbose: false, httpEventsHandler: { onDataReceive: (data: ArrayBuffer): void => {
        if (tooLarge) return;
        if (received + data.byteLength > buffer.byteLength) { tooLarge = true; session.cancel(); return; }
        buffer.set(new Uint8Array(data), received); received += data.byteLength;
      } } }
    });
    const response = await session.fetch(request);
    if (tooLarge) throw new Error(localized($r('app.string.settings_core_subscription_exceeds_512_kib_122')));
    if (response.statusCode >= 300 && response.statusCode < 400) throw new Error(localized($r('app.string.settings_core_subscription_url_redirects_enter_the_final_https_url_123')));
    if (response.statusCode !== 200) throw new Error(localized($r('app.string.settings_subscription_http_status'), response.statusCode));
    // RCP omits response.body when onDataReceive is registered. Decode the collected bytes,
    // after all chunks arrive so multi-byte characters split across chunks stay intact.
    const content = new util.TextDecoder('utf-8', { fatal: true }).decodeToString(buffer.subarray(0, received));
    if (new util.TextEncoder().encodeInto(content).byteLength > 512 * 1024) throw new Error(localized($r('app.string.settings_core_subscription_exceeds_512_kib_122')));
    if (!content.trim()) throw new Error(localized($r('app.string.settings_core_subscription_content_is_empty_125')));
    return content;
  } catch (error) {
    const message = (error as Error).message;
    if (tooLarge) throw new Error(localized($r('app.string.settings_core_subscription_exceeds_512_kib_122')));
    if (message.startsWith(localized($r('app.string.settings_core_subscription_126')))) throw new Error(message);
    const code = (error as SubscriptionRequestFailure)?.code;
    const detail = typeof code === 'number' && Number.isSafeInteger(code) ? localized($r('app.string.settings_subscription_network_code'), code) : '';
    throw new Error(localized($r('app.string.settings_subscription_download_failed'), detail));
  } finally { buffer.fill(0); session.close(); }
}
