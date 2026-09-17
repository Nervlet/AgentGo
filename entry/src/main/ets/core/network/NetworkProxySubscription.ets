import { rcp } from '@kit.RemoteCommunicationKit';
import { util } from '@kit.ArkTS';

/** Subscription traffic never enters ArkWeb; redirects cannot forward a secret URL. */
export async function fetchProxySubscription(address: string, proxy: rcp.ProxyConfiguration): Promise<string> {
  const session = rcp.createSession();
  let received = 0; let tooLarge = false;
  try {
  const request = new rcp.Request(address, 'GET', { 'User-Agent': 'AgentGo-Mihomo/1.0', 'Accept': 'application/yaml, text/yaml, text/plain' },
    undefined, undefined, undefined, {
      proxy, transfer: { autoRedirect: false, timeout: { connectMs: 15000, transferMs: 45000 } },
      tracing: { verbose: false, httpEventsHandler: { onDataReceive: (data: ArrayBuffer): void => {
        received += data.byteLength;
        if (received > 512 * 1024) { tooLarge = true; session.cancel(); }
      } } }
    });
    const response = await session.fetch(request);
    if (tooLarge) throw new Error('订阅超过 512 KiB');
    if (response.statusCode >= 300 && response.statusCode < 400) throw new Error('订阅地址发生跳转，请填写最终 HTTPS 地址');
    if (response.statusCode !== 200) throw new Error('订阅服务返回 HTTP ' + response.statusCode);
    const content = response.toString() ?? '';
    if (new util.TextEncoder().encodeInto(content).byteLength > 512 * 1024) throw new Error('订阅超过 512 KiB');
    if (!content.trim()) throw new Error('订阅内容为空');
    return content;
  } catch (error) {
    const message = (error as Error).message;
    if (tooLarge) throw new Error('订阅超过 512 KiB');
    if (message.startsWith('订阅')) throw new Error(message);
    throw new Error('无法下载订阅，请检查网络或使用离线导入');
  } finally { session.close(); }
}
