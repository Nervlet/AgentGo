import { CodexLoginState } from '../../../core/agent/oauth/CodexOAuth';
import { HostProfile } from '../../../core/ssh/HostProfile';

export function codexLoginPending(state: CodexLoginState): boolean {
  return state.status === 'starting' || state.status === 'pending' || state.status === 'completing';
}
export function codexLoginLabel(state: CodexLoginState): string {
  if (state.status === 'starting') return '正在获取验证码';
  if (state.status === 'pending') return '等待浏览器授权';
  if (state.status === 'completing') return '正在保存授权';
  if (state.status === 'success') return '已登录 ChatGPT';
  if (state.status === 'expired') return '验证码已过期';
  if (state.status === 'cancelled') return '登录已取消';
  if (state.status === 'error') return '登录未完成';
  return '登录你的 ChatGPT 账号';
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
