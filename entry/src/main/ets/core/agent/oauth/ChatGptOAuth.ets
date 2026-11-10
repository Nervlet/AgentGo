import { localized } from '../../../shared/i18n/Localization';
import { OAuthCancellation, OAuthResponse, OAuthTransport, CodexLoginState, CodexLoginStatus } from './CodexOAuth';
import { OAuthCredential, ChatGptRegistration, copyOAuthCredential, clearOAuthCredential } from './OAuthCredential';
export const CHATGPT_TOKEN_URL: string = 'https://auth.openai.com/api/accounts/oauth/token';
export const CHATGPT_MODELS_URL: string = 'https://api.openai.com/v1/models';
export const CHATGPT_JWKS_URL: string = 'https://auth.openai.com/.well-known/jwks.json';
const RESOURCE: string = 'https://api.openai.com/v1';
const SCOPE: string = 'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct';
export interface ChatGptTransport extends OAuthTransport { get(url: string, cancellation: OAuthCancellation, access?: string): Promise<OAuthResponse>; }
export interface ChatGptCallback { redirectUri: string; result: Promise<string>; close: () => void; }
export interface ChatGptIdentity { subject: string; accountId: string; }
export interface ChatGptPlatform {
  hostId(): string;
  random(): string;
  challenge(verifier: string): Promise<string>;
  listen(state: string, cancellation: OAuthCancellation): Promise<ChatGptCallback>;
  verify(idToken: string, clientId: string, nonce: string | undefined, cancellation: OAuthCancellation): Promise<ChatGptIdentity>;
}
interface ChatGptTokenResponse { access_token?: string; refresh_token?: string; id_token?: string; expires_in?: number; token_type?: string; scope?: string; }
interface ChatGptModel { slug?: string; visibility?: string; }
interface ChatGptModels { models?: ChatGptModel[]; }
export function oauthForm(fields: Record<string, string>): string { return Object.keys(fields).map((key: string) => encodeURIComponent(key) + '=' + encodeURIComponent(fields[key])).join('&'); }
export function chatGptCallbackFields(value: string, redirectUri: string, state: string): Record<string, string> {
  if (!value.startsWith(redirectUri + '?') || value.length > 16000 || value.includes('#')) throw new Error(localized($r('app.string.agent_invalid_sign_in_callback_url_441')));
  const fields: Record<string, string> = {};
  for (const item of value.slice(redirectUri.length + 1).split('&')) {
    const split = item.indexOf('='); if (split < 1) continue;
    const key = decodeURIComponent(item.slice(0, split));
    if (!['code', 'state', 'client_id', 'scope', 'error', 'error_description'].includes(key)) continue;
    if (fields[key] !== undefined) throw new Error(localized($r('app.string.agent_duplicate_sign_in_callback_parameters_442')));
    fields[key] = decodeURIComponent(item.slice(split + 1).replace(/\+/g, ' '));
  }
  if (!fields.state || fields.state !== state) throw new Error(localized($r('app.string.agent_the_callback_does_not_belong_to_this_authorization_try_443')));
  return fields;
}

/** OpenAI's public-client Sign in with ChatGPT flow. No client secret or API key. */
export class ChatGptOAuth {
  private transport: ChatGptTransport;
  private platform: ChatGptPlatform;
  private commit: (value: OAuthCredential, active: () => boolean) => Promise<string>;
  private current: CodexLoginState = new CodexLoginState();
  private cancellation?: OAuthCancellation;
  private listeners: Set<(state: CodexLoginState) => void> = new Set<(state: CodexLoginState) => void>();
  constructor(transport: ChatGptTransport, platform: ChatGptPlatform, commit: (value: OAuthCredential, active: () => boolean) => Promise<string>) {
    this.transport = transport; this.platform = platform; this.commit = commit;
  }
  status(): CodexLoginState { return { status: this.current.status, verificationUri: this.current.verificationUri, userCode: '', expiresAt: this.current.expiresAt, message: this.current.message, accountId: this.current.accountId }; }
  subscribe(listener: (state: CodexLoginState) => void): () => void { this.listeners.add(listener); return (): void => { this.listeners.delete(listener); }; }
  private publish(status: CodexLoginStatus, message: string, address: string = '', accountId: string = ''): void {
    this.current = { status, message, verificationUri: address, accountId, userCode: '', expiresAt: 0 };
    this.listeners.forEach((listener) => { try { listener(this.status()); } catch (_) {} });
  }
  cancel(): void { this.cancellation?.cancel(); this.cancellation = undefined; if (['starting', 'pending', 'completing'].includes(this.current.status)) this.publish('cancelled', localized($r('app.string.agent_sign_in_canceled_41'))); }
  async begin(previous?: OAuthCredential): Promise<CodexLoginState> {
    this.cancel(); const cancellation = new OAuthCancellation(); this.cancellation = cancellation;
    const prior = previous ? copyOAuthCredential(previous) : undefined;
    this.publish('starting', localized($r('app.string.agent_preparing_secure_sign_in_444')));
    let callback: ChatGptCallback | undefined;
    try {
      const state = this.platform.random();
      const nonce = this.platform.random();
      const verifier = this.platform.random();
      const challenge = await this.platform.challenge(verifier); cancellation.check();
      callback = await this.platform.listen(state, cancellation); cancellation.check();
      const registration = prior?.chatgpt;
      const fields: Record<string, string> = { 'client_id': registration?.clientId ?? 'dynamic_agent_client',
        'ext_agent_host_id': this.platform.hostId(), 'response_type': 'code', 'redirect_uri': callback.redirectUri, 'scope': SCOPE,
        'resource': RESOURCE, 'state': state, 'nonce': nonce, 'code_challenge_method': 'S256', 'code_challenge': challenge };
      if (registration) fields['id_token_hint'] = registration.idToken;
      else fields['agent_name_hint'] = 'AgentGo';
      const address = 'https://auth.openai.com/api/accounts/authorize?' + oauthForm(fields);
      this.publish('pending', localized($r('app.string.agent_complete_authorization_in_the_system_browser_then_return_to_445')), address);
      this.finish(callback, state, nonce, verifier, prior, cancellation).catch(() => {});
    } catch (error) {
      callback?.close(); if (prior) clearOAuthCredential(prior);
      if (!cancellation.cancelled) this.publish('error', (error as Error).message);
    }
    return this.status();
  }
  private async finish(callback: ChatGptCallback, state: string, nonce: string, verifier: string, prior: OAuthCredential | undefined, cancellation: OAuthCancellation): Promise<void> {
    let credential: OAuthCredential | undefined;
    try {
      const fields = chatGptCallbackFields(await callback.result, callback.redirectUri, state); cancellation.check();
      if (fields.error) throw new Error(fields.error === 'access_denied' ? localized($r('app.string.agent_chatgpt_plan_authorization_was_not_granted_you_can_sign_446')) : localized($r('app.string.agent_chatgpt_sign_in_incomplete_try_again_447')));
      const clientId = fields.client_id ?? prior?.chatgpt?.clientId;
      if (!clientId || clientId === 'dynamic_agent_client' || !/^[A-Za-z0-9_-]{1,200}$/.test(clientId) ||
        (prior?.chatgpt && clientId !== prior.chatgpt.clientId) || !fields.code) throw new Error(localized($r('app.string.agent_chatgpt_registration_is_incomplete_or_does_not_match_sign_448')));
      this.publish('completing', localized($r('app.string.agent_verifying_identity_and_available_models_449')));
      const response = await this.transport.post(CHATGPT_TOKEN_URL, oauthForm({ 'grant_type': 'authorization_code', 'client_id': clientId,
        'code': fields.code, 'code_verifier': verifier, 'redirect_uri': callback.redirectUri, 'resource': RESOURCE }), true, cancellation);
      cancellation.check();
      if (response.status !== 200) throw new Error(localized($r('app.string.agent_chatgpt_authorization_exchange_failed_sign_in_again_450')));
      const value = this.parseToken(response.body);
      if (!value.id_token) throw new Error(localized($r('app.string.agent_chatgpt_did_not_return_an_identity_token_451')));
      const identity = await this.platform.verify(value.id_token, clientId, nonce, cancellation);
      if (prior?.chatgpt && identity.subject !== prior.chatgpt.subject) throw new Error(localized($r('app.string.agent_the_returned_account_does_not_match_the_selected_account_452')));
      credential = await this.credential(value, { clientId, hostId: this.platform.hostId(), idToken: value.id_token, subject: identity.subject, scopes: [], modelIds: [] }, identity.accountId, cancellation);
      cancellation.check();
      const accountId = await this.commit(credential, (): boolean => !cancellation.cancelled && this.cancellation === cancellation);
      if (!cancellation.cancelled) this.publish('success', localized($r('app.string.agent_connected_to_chatgpt_453')), '', accountId);
    } catch (error) {
      if (!cancellation.cancelled) this.publish('error', (error as Error).message || localized($r('app.string.agent_chatgpt_sign_in_failed_454')));
    } finally { callback.close(); if (prior) clearOAuthCredential(prior); if (credential) clearOAuthCredential(credential); }
  }
  private parseToken(body: string): ChatGptTokenResponse {
    try { return JSON.parse(body) as ChatGptTokenResponse; } catch (_) { throw new Error(localized($r('app.string.agent_chatgpt_returned_an_invalid_authorization_response_455'))); }
  }
  private async credential(value: ChatGptTokenResponse, registration: ChatGptRegistration, accountId: string, cancellation: OAuthCancellation): Promise<OAuthCredential> {
    const scopes = (value.scope ?? '').split(/\s+/).filter((scope: string) => !!scope);
    if (!scopes.includes('chatgpt.tokens.use.direct') || value.token_type?.toLowerCase() !== 'bearer') throw new Error(localized($r('app.string.agent_chatgpt_plan_access_was_not_granted_authorize_again_456')));
    if (!value.access_token || !value.refresh_token || !Number.isSafeInteger(value.expires_in) || value.expires_in! < 60 || value.expires_in! > 86400 * 30) throw new Error(localized($r('app.string.agent_chatgpt_returned_invalid_credentials_or_expiry_information_457')));
    const models = await this.transport.get(CHATGPT_MODELS_URL, cancellation, value.access_token); cancellation.check();
    if (models.status !== 200) throw new Error(localized($r('app.string.agent_could_not_read_available_chatgpt_models_check_subscription_permissions_458')));
    let catalog: ChatGptModels;
    try { catalog = JSON.parse(models.body) as ChatGptModels; } catch (_) { throw new Error(localized($r('app.string.agent_invalid_chatgpt_model_list_459'))); }
    if (!Array.isArray(catalog.models)) throw new Error(localized($r('app.string.agent_invalid_chatgpt_model_list_459')));
    const modelIds = catalog.models.filter((model: ChatGptModel) => model.visibility === 'list' && typeof model.slug === 'string' && /^[A-Za-z0-9._:/-]{1,200}$/.test(model.slug)).map((model: ChatGptModel) => model.slug!).slice(0, 200);
    if (!modelIds.length) throw new Error(localized($r('app.string.agent_no_available_models_were_provided_for_this_chatgpt_account_460')));
    return copyOAuthCredential({ access: value.access_token, refresh: value.refresh_token, expiresAt: Date.now() + value.expires_in! * 1000 - 30000, accountId,
      chatgpt: { clientId: registration.clientId, hostId: registration.hostId, idToken: registration.idToken, subject: registration.subject, scopes, modelIds } });
  }
  async refresh(previous: OAuthCredential): Promise<OAuthCredential> {
    const old = copyOAuthCredential(previous);
    const cancellation = new OAuthCancellation();
    try {
      if (!old.chatgpt || old.chatgpt.hostId !== this.platform.hostId()) throw new Error(localized($r('app.string.agent_chatgpt_authorization_does_not_belong_to_this_device_sign_461')));
      const response = await this.transport.post(CHATGPT_TOKEN_URL, oauthForm({ 'grant_type': 'refresh_token', 'client_id': old.chatgpt.clientId,
        'refresh_token': old.refresh, 'resource': RESOURCE }), true, cancellation);
      if (response.status !== 200) throw new Error(localized($r('app.string.agent_chatgpt_authorization_refresh_failed_sign_in_again_462')));
      const value = this.parseToken(response.body);
      if (value.id_token) {
        const identity = await this.platform.verify(value.id_token, old.chatgpt.clientId, undefined, cancellation);
        if (identity.subject !== old.chatgpt.subject) throw new Error(localized($r('app.string.agent_chatgpt_account_does_not_match_sign_in_again_463')));
        old.chatgpt.idToken = value.id_token;
      }
      value.refresh_token = value.refresh_token || old.refresh;
      value.scope = value.scope || old.chatgpt.scopes.join(' ');
      return await this.credential(value, old.chatgpt, old.accountId, cancellation);
    } finally { clearOAuthCredential(old); }
  }
}
