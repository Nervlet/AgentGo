import { localized } from '../../../shared/i18n/Localization';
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
  if (!link) throw new Error(localized($r('app.string.workspace_only_valid_http_or_https_links_are_supported')));
  try { await context.openLink(link); }
  catch (_) { throw new Error(localized($r('app.string.workspace_could_not_open_the_link_copy_it_and'))); }
}

export async function copyTerminalLink(value: string): Promise<void> {
  const link = validateTerminalLink(value);
  if (!link) throw new Error(localized($r('app.string.workspace_only_valid_http_or_https_links_are_supported')));
  try { await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, link)); }
  catch (_) { throw new Error(localized($r('app.string.workspace_could_not_copy_try_again'))); }
}
