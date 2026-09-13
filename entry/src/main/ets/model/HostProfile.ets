export type AuthenticationKind = 'password' | 'privateKey';

export interface HostProfile {
  id: string;
  name: string;
  hostname: string;
  port: number;
  username: string;
  authentication: AuthenticationKind;
  credentialId?: string;
  isDemo?: boolean;
  /** Retained only as the identity of historical sessions. */
  removed?: boolean;
}

export function isAvailableHost(host: HostProfile): boolean {
  return host.removed !== true && host.isDemo !== true;
}

export interface HostDraft {
  name: string; hostname: string; username: string; port: string; authentication: AuthenticationKind; credentialId?: string;
}
export function parseHostProfile(draft: HostDraft, id: string): HostProfile {
  if (!draft.name.trim() || !draft.hostname.trim() || !draft.username.trim()) throw new Error('请填写名称、主机地址和用户名');
  if (/[\s\/\0]/.test(draft.hostname.trim()) || /[\s\0]/.test(draft.username.trim())) throw new Error('地址无需 ssh:// 前缀，地址和用户名不能包含空格');
  const port = Number(draft.port);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('端口请输入 1–65535 之间的整数');
  return { id, name: draft.name.trim(), hostname: draft.hostname.trim(), username: draft.username.trim(), port,
    authentication: draft.authentication, credentialId: draft.credentialId || undefined, isDemo: false };
}
