import { localized } from '../../../shared/i18n/Localization';
import { CodexLoginState } from '../../../core/agent/oauth/CodexOAuth';
import { HostProfile } from '../../../core/ssh/HostProfile';

export function codexLoginPending(state: CodexLoginState): boolean {
  return state.status === 'starting' || state.status === 'pending' || state.status === 'completing';
}
export function codexLoginLabel(state: CodexLoginState): string {
  if (state.status === 'starting') return localized($r('app.string.settings_getting_verification_code_0'));
  if (state.status === 'pending') return localized($r('app.string.settings_waiting_for_browser_authorization_1'));
  if (state.status === 'completing') return localized($r('app.string.settings_saving_authorization_2'));
  if (state.status === 'success') return localized($r('app.string.settings_signed_in_to_chatgpt_3'));
  if (state.status === 'expired') return localized($r('app.string.settings_verification_code_expired_4'));
  if (state.status === 'cancelled') return localized($r('app.string.settings_sign_in_canceled_5'));
  if (state.status === 'error') return localized($r('app.string.settings_sign_in_incomplete_6'));
  return localized($r('app.string.settings_sign_in_to_your_chatgpt_account_7'));
}
export function sameCodexHosts(first: string[], second: string[]): boolean {
  const a = Array.from(new Set<string>(first)).sort();
  const b = Array.from(new Set<string>(second)).sort();
  return a.length === b.length && a.every((id: string, index: number): boolean => id === b[index]);
}
/** Explicit selections only; newly added machines are never implicitly trusted. */
export function availableCodexHostIds(selected: string[], hosts: HostProfile[]): string[] {
  return Array.from(new Set<string>(selected)).filter((id: string): boolean =>
    hosts.some((host: HostProfile): boolean => host.id === id && !host.removed));
}
/** The code is entered only on the official ChatGPT device authorization page. */
export function officialCodexVerificationUri(value: string): string {
  return value === 'https://auth.openai.com/codex/device' || value === 'https://auth.openai.com/codex/device/' ? value : '';
}
