import { localized } from '../../../shared/i18n/Localization';
/** This value never crosses ArkWeb, the remote protocol, or public account state. */
export interface OAuthCredential {
  access: string;
  refresh: string;
  expiresAt: number;
  accountId: string;
  chatgpt?: ChatGptRegistration;
}
export interface ChatGptRegistration { clientId: string; hostId: string; idToken: string; subject: string; scopes: string[]; modelIds: string[]; }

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
  let registration: ChatGptRegistration | undefined;
  if (value.chatgpt) {
    const item = value.chatgpt;
    if (typeof item.clientId !== 'string' || !/^[A-Za-z0-9_-]{1,200}$/.test(item.clientId) || item.clientId === 'dynamic_agent_client' ||
      typeof item.hostId !== 'string' || !/^urn:uuid:[a-f0-9-]{36}$/.test(item.hostId) ||
      typeof item.subject !== 'string' || !item.subject || item.subject.length > 256 || /[\u0000-\u0020]/.test(item.subject) ||
      typeof item.idToken !== 'string' || item.idToken.length > 32000 || !/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(item.idToken) ||
      !Array.isArray(item.scopes) || item.scopes.length > 30 || !item.scopes.includes('chatgpt.tokens.use.direct') ||
      item.scopes.some((scope: string) => typeof scope !== 'string' || !/^[A-Za-z0-9._:-]{1,100}$/.test(scope)) ||
      !Array.isArray(item.modelIds) || !item.modelIds.length || item.modelIds.length > 200 ||
      item.modelIds.some((id: string) => typeof id !== 'string' || !/^[A-Za-z0-9._:/-]{1,200}$/.test(id))) throw new Error(localized($r('app.string.agent_invalid_chatgpt_registration_sign_in_again_495')));
    registration = { clientId: item.clientId, hostId: item.hostId, subject: item.subject, idToken: item.idToken, scopes: item.scopes.slice(), modelIds: item.modelIds.slice() };
  }
  return { access: value.access, refresh: value.refresh, expiresAt: value.expiresAt, accountId: value.accountId, chatgpt: registration };
}

export function clearOAuthCredential(value: OAuthCredential): void { value.access = ''; value.refresh = ''; if (value.chatgpt) value.chatgpt.idToken = ''; }
