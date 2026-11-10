import { localized } from '../../../shared/i18n/Localization';
/** This value never crosses ArkWeb, the remote protocol, or public account state. */
export interface OAuthCredential {
  access: string;
  refresh: string;
  expiresAt: number;
  accountId: string;
}

export interface OAuthSecretStorage {
  read(id: string): Promise<OAuthCredential>;
  write(id: string, value: OAuthCredential): Promise<void>;
  remove(id: string): Promise<void>;
}

export function copyOAuthCredential(value: OAuthCredential): OAuthCredential {
  if (!value || typeof value.access !== 'string' || typeof value.refresh !== 'string' ||
    !value.access || !value.refresh || value.access.length > 16384 || value.refresh.length > 16384 ||
    /[\u0000-\u0020\u007f]/.test(value.access + value.refresh) ||
    !Number.isSafeInteger(value.expiresAt) || value.expiresAt <= 0 ||
    typeof value.accountId !== 'string' || !/^[a-zA-Z0-9_-]{1,200}$/.test(value.accountId)) {
    throw new Error(localized($r('app.string.agent_invalid_sign_in_credentials_sign_in_again_494')));
  }
  return { access: value.access, refresh: value.refresh, expiresAt: value.expiresAt, accountId: value.accountId };
}

export function clearOAuthCredential(value: OAuthCredential): void { value.access = ''; value.refresh = ''; }
