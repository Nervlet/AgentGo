import { localized } from '../../shared/i18n/Localization';
export type AuthenticationKind = 'password' | 'privateKey';
/** Explicit, device-owned environments. Ordinary loopback SSH profiles remain ordinary. */
export type LocalHostEnvironment = 'hishell' | 'linux';

export interface HostProfile {
  id: string;
  name: string;
  hostname: string;
  port: number;
  username: string;
  authentication: AuthenticationKind;
  credentialId?: string;
  localEnvironment?: LocalHostEnvironment;
  /** Retained only as the identity of historical sessions. */
  removed?: boolean;
}

export interface HostDraft {
  name: string; hostname: string; username: string; port: string; authentication: AuthenticationKind; credentialId?: string;
  localEnvironment?: LocalHostEnvironment;
}
export function parseHostProfile(draft: HostDraft, id: string): HostProfile {
  if (!draft.name.trim() || !draft.hostname.trim() || !draft.username.trim()) throw new Error(localized($r('app.string.workspace_enter_a_name_host_address_and_username')));
  if (/[\s\/\0]/.test(draft.hostname.trim()) || /[\s\0]/.test(draft.username.trim())) throw new Error(localized($r('app.string.workspace_do_not_include_ssh_in_the_address_the')));
  const port = Number(draft.port);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error(localized($r('app.string.workspace_enter_a_whole_number_port_from_1_to')));
  const localEnvironment = draft.localEnvironment;
  if ((localEnvironment !== undefined && localEnvironment !== 'hishell' && localEnvironment !== 'linux') ||
    (localEnvironment && draft.hostname.trim() !== '127.0.0.1') ||
    (localEnvironment === 'hishell' && (draft.username.trim() !== 'ohos' || draft.authentication !== 'privateKey'))) {
    throw new Error(localized($r('app.string.settings_local_ssh_invalid_endpoint')));
  }
  const host: HostProfile = { id, name: draft.name.trim(), hostname: draft.hostname.trim(), username: draft.username.trim(), port,
    authentication: draft.authentication, credentialId: localEnvironment === 'hishell' ? undefined : draft.credentialId || undefined };
  if (localEnvironment) host.localEnvironment = localEnvironment;
  return host;
}
