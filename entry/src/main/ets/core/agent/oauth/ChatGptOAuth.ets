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
  if (!value.startsWith(redirectUri + '?') || value.length > 16000 || value.includes('#')) throw new Error('登录回调地址无效');
  const fields: Record<string, string> = {};
  for (const item of value.slice(redirectUri.length + 1).split('&')) {
    const split = item.indexOf('='); if (split < 1) continue;
    const key = decodeURIComponent(item.slice(0, split));
    if (!['code', 'state', 'client_id', 'scope', 'error', 'error_description'].includes(key)) continue;
    if (fields[key] !== undefined) throw new Error('登录回调参数重复');
    fields[key] = decodeURIComponent(item.slice(split + 1).replace(/\+/g, ' '));
  }
  if (!fields.state || fields.state !== state) throw new Error('登录回调不属于此次授权，请重试');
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
  cancel(): void { this.cancellation?.cancel(); this.cancellation = undefined; if (['starting', 'pending', 'completing'].includes(this.current.status)) this.publish('cancelled', '登录已取消'); }
  async begin(previous?: OAuthCredential): Promise<CodexLoginState> {
    this.cancel(); const cancellation = new OAuthCancellation(); this.cancellation = cancellation;
    const prior = previous ? copyOAuthCredential(previous) : undefined;
    this.publish('starting', '正在准备安全登录');
    let callback: ChatGptCallback | undefined;
    try {
      const state = this.platform.random(), nonce = this.platform.random(), verifier = this.platform.random();
      const challenge = await this.platform.challenge(verifier); cancellation.check();
      callback = await this.platform.listen(state, cancellation); cancellation.check();
      const registration = prior?.chatgpt;
      const fields: Record<string, string> = { 'client_id': registration?.clientId ?? 'dynamic_agent_client',
        'ext_agent_host_id': this.platform.hostId(), 'response_type': 'code', 'redirect_uri': callback.redirectUri, 'scope': SCOPE,
        'resource': RESOURCE, 'state': state, 'nonce': nonce, 'code_challenge_method': 'S256', 'code_challenge': challenge };
      if (registration) fields['id_token_hint'] = registration.idToken;
      else fields['agent_name_hint'] = 'AgentGo';
      const address = 'https://auth.openai.com/api/accounts/authorize?' + oauthForm(fields);
      this.publish('pending', '在系统浏览器中完成授权，然后返回 AgentGo', address);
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
      if (fields.error) throw new Error(fields.error === 'access_denied' ? '未同意 ChatGPT 计划使用授权，可重新登录' : 'ChatGPT 登录未完成，请重试');
      const clientId = fields.client_id ?? prior?.chatgpt?.clientId;
      if (!clientId || clientId === 'dynamic_agent_client' || !/^[A-Za-z0-9_-]{1,200}$/.test(clientId) ||
        (prior?.chatgpt && clientId !== prior.chatgpt.clientId) || !fields.code) throw new Error('ChatGPT 注册信息不完整或不匹配，请重新登录');
      this.publish('completing', '正在验证身份与可用模型');
      const response = await this.transport.post(CHATGPT_TOKEN_URL, oauthForm({ 'grant_type': 'authorization_code', 'client_id': clientId,
        'code': fields.code, 'code_verifier': verifier, 'redirect_uri': callback.redirectUri, 'resource': RESOURCE }), true, cancellation);
      cancellation.check();
      if (response.status !== 200) throw new Error('ChatGPT 授权交换失败，请重新登录');
      const value = this.parseToken(response.body);
      if (!value.id_token) throw new Error('ChatGPT 未返回身份凭证');
      const identity = await this.platform.verify(value.id_token, clientId, nonce, cancellation);
      if (prior?.chatgpt && identity.subject !== prior.chatgpt.subject) throw new Error('返回账号与当前选择不符，原授权已保留');
      credential = await this.credential(value, { clientId, hostId: this.platform.hostId(), idToken: value.id_token, subject: identity.subject, scopes: [], modelIds: [] }, identity.accountId, cancellation);
      cancellation.check();
      const accountId = await this.commit(credential, (): boolean => !cancellation.cancelled && this.cancellation === cancellation);
      if (!cancellation.cancelled) this.publish('success', '已连接 ChatGPT', '', accountId);
    } catch (error) {
      if (!cancellation.cancelled) this.publish('error', (error as Error).message || 'ChatGPT 登录失败');
    } finally { callback.close(); if (prior) clearOAuthCredential(prior); if (credential) clearOAuthCredential(credential); }
  }
  private parseToken(body: string): ChatGptTokenResponse {
    try { return JSON.parse(body) as ChatGptTokenResponse; } catch (_) { throw new Error('ChatGPT 返回无效的授权响应'); }
  }
  private async credential(value: ChatGptTokenResponse, registration: ChatGptRegistration, accountId: string, cancellation: OAuthCancellation): Promise<OAuthCredential> {
    const scopes = (value.scope ?? '').split(/\s+/).filter((scope: string) => !!scope);
    if (!scopes.includes('chatgpt.tokens.use.direct') || value.token_type?.toLowerCase() !== 'bearer') throw new Error('未获准使用 ChatGPT 计划，请重新授权');
    if (!value.access_token || !value.refresh_token || !Number.isSafeInteger(value.expires_in) || value.expires_in! < 60 || value.expires_in! > 86400 * 30) throw new Error('ChatGPT 返回的凭据或有效期无效');
    const models = await this.transport.get(CHATGPT_MODELS_URL, cancellation, value.access_token); cancellation.check();
    if (models.status !== 200) throw new Error('无法读取 ChatGPT 可用模型，请检查订阅权限后重试');
    let catalog: ChatGptModels;
    try { catalog = JSON.parse(models.body) as ChatGptModels; } catch (_) { throw new Error('ChatGPT 模型列表无效'); }
    if (!Array.isArray(catalog.models)) throw new Error('ChatGPT 模型列表无效');
    const modelIds = catalog.models.filter((model: ChatGptModel) => model.visibility === 'list' && typeof model.slug === 'string' && /^[A-Za-z0-9._:/-]{1,200}$/.test(model.slug)).map((model: ChatGptModel) => model.slug!).slice(0, 200);
    if (!modelIds.length) throw new Error('此 ChatGPT 账号暂未提供可用模型');
    return copyOAuthCredential({ access: value.access_token, refresh: value.refresh_token, expiresAt: Date.now() + value.expires_in! * 1000 - 30000, accountId,
      chatgpt: { clientId: registration.clientId, hostId: registration.hostId, idToken: registration.idToken, subject: registration.subject, scopes, modelIds } });
  }
  async refresh(previous: OAuthCredential): Promise<OAuthCredential> {
    const old = copyOAuthCredential(previous), cancellation = new OAuthCancellation();
    try {
      if (!old.chatgpt || old.chatgpt.hostId !== this.platform.hostId()) throw new Error('ChatGPT 授权不属于此设备，请重新登录');
      const response = await this.transport.post(CHATGPT_TOKEN_URL, oauthForm({ 'grant_type': 'refresh_token', 'client_id': old.chatgpt.clientId,
        'refresh_token': old.refresh, 'resource': RESOURCE }), true, cancellation);
      if (response.status !== 200) throw new Error('ChatGPT 授权刷新失败，请重新登录');
      const value = this.parseToken(response.body);
      if (value.id_token) {
        const identity = await this.platform.verify(value.id_token, old.chatgpt.clientId, undefined, cancellation);
        if (identity.subject !== old.chatgpt.subject) throw new Error('ChatGPT 账号不匹配，请重新登录');
        old.chatgpt.idToken = value.id_token;
      }
      value.refresh_token = value.refresh_token || old.refresh;
      value.scope = value.scope || old.chatgpt.scopes.join(' ');
      return await this.credential(value, old.chatgpt, old.accountId, cancellation);
    } finally { clearOAuthCredential(old); }
  }
}
