import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { url } from '@kit.ArkTS';

export function validateTerminalLink(value: string): string | undefined {
  if (!value || value.length > 8192 || /[\s\u0000-\u001f\u007f]/.test(value)) return undefined;
  try {
    const parsed = new url.URL(value);
    if ((parsed.protocol !== 'http:' && parsed.protocol !== 'https:') || !parsed.hostname || parsed.username || parsed.password) return undefined;
    return parsed.toString();
  } catch (_) { return undefined; }
}

export async function openTerminalLink(context: common.UIAbilityContext, value: string): Promise<void> {
  const link = validateTerminalLink(value);
  if (!link) throw new Error('仅支持有效的 HTTP 或 HTTPS 链接');
  try { await context.openLink(link); }
  catch (_) { throw new Error('无法打开链接，可以复制后在浏览器中打开'); }
}

export async function copyTerminalLink(value: string): Promise<void> {
  const link = validateTerminalLink(value);
  if (!link) throw new Error('仅支持有效的 HTTP 或 HTTPS 链接');
  try { await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, link)); }
  catch (_) { throw new Error('复制失败，请重试'); }
}
