import { localized } from '../../../shared/i18n/Localization';
import { OAuthCredential, copyOAuthCredential, clearOAuthCredential } from './OAuthCredential';

// Protocol matches the pinned Pi 0.85.1 OpenAI device-code implementation.
export const CODEX_AUTH_ORIGIN: string = 'https://auth.openai.com';
export const CODEX_DEVICE_URI: string = CODEX_AUTH_ORIGIN + '/codex/device';
const CLIENT_ID: string = 'app_EMoamEEZ73f0CkXaXp7hrann';
export const CODEX_USER_CODE_URL: string = CODEX_AUTH_ORIGIN + '/api/accounts/deviceauth/usercode';
export const CODEX_DEVICE_TOKEN_URL: string = CODEX_AUTH_ORIGIN + '/api/accounts/deviceauth/token';
export const CODEX_TOKEN_URL: string = CODEX_AUTH_ORIGIN + '/oauth/token';
export type CodexLoginStatus = 'idle' | 'starting' | 'pending' | 'completing' | 'success' | 'cancelled' | 'expired' | 'error';
export class CodexLoginState {
  status: CodexLoginStatus = 'idle'; verificationUri: string = ''; userCode: string = '';
  expiresAt: number = 0; message: string = ''; accountId: string = '';
}
export class OAuthCancellation {
  cancelled: boolean = false;
  private listeners: Set<() => void> = new Set<() => void>();
  subscribe(listener: () => void): () => void {
    if (this.cancelled) { listener(); return (): void => {}; }
    this.listeners.add(listener); return (): void => { this.listeners.delete(listener); };
  }
  cancel(): void { if (this.cancelled) return; this.cancelled = true;
    this.listeners.forEach((listener: () => void): void => { try { listener(); } catch (_) {} }); this.listeners.clear(); }
  check(): void { if (this.cancelled) throw new Error(localized($r('app.string.agent_sign_in_canceled_41'))); }
}
export class OAuthTransportError extends Error {}
export class OAuthAuthorizationError extends Error {
  status: number;
  constructor(status: number) {
    super(localized(status === 429 ? $r('app.string.agent_oauth_rate_limited') : status >= 500 ?
      $r('app.string.agent_oauth_service_unavailable') : $r('app.string.agent_oauth_reauthorization_required')));
    this.status = status;
  }
}
export interface OAuthResponse { status: number; body: string; }
export interface OAuthTransport { post(url: string, body: string, form: boolean, cancellation: OAuthCancellation): Promise<OAuthResponse>; }
export interface OAuthTimer { wait(milliseconds: number, cancellation: OAuthCancellation): Promise<void>; }
export class CodexOAuthTimer implements OAuthTimer {
  wait(milliseconds: number, cancellation: OAuthCancellation): Promise<void> {
    cancellation.check();
    return new Promise<void>((resolve, reject): void => {
      let unsubscribe: () => void = (): void => {};
      const timer = setTimeout((): void => { unsubscribe(); resolve(); }, milliseconds);
      unsubscribe = cancellation.subscribe((): void => { clearTimeout(timer); reject(new Error(localized($r('app.string.agent_sign_in_canceled_41')))); });
    });
  }
}
interface DeviceResponse { device_auth_id?: string; user_code?: string; interval?: number | string; }
interface PollResponse { authorization_code?: string; code_verifier?: string; error?: string | OAuthErrorBody; }
interface OAuthErrorBody { code?: string; }
interface TokenResponse { access_token?: string; refresh_token?: string; expires_in?: number; }
interface AccountClaim { chatgpt_account_id?: string; }
interface TokenClaims { exp?: number; }
type LoginCommit = (value: OAuthCredential, active: () => boolean) => Promise<string>;
type TokenDecoder = (base64url: string) => string;
function stateCopy(state: CodexLoginState): CodexLoginState {
  return { status: state.status, verificationUri: state.verificationUri, userCode: state.userCode,
    expiresAt: state.expiresAt, message: state.message, accountId: state.accountId };
}
function formBody(fields: Record<string, string>): string {
  return Object.keys(fields).map((key: string): string => encodeURIComponent(key) + '=' + encodeURIComponent(fields[key])).join('&');
}
function protocolString(value: string | undefined, max: number): boolean {
  return typeof value === 'string' && value.length > 0 && value.length <= max && !/[\u0000-\u0020\u007f]/.test(value);
}
export class CodexOAuth {
  private transport: OAuthTransport; private timer: OAuthTimer; private decode: TokenDecoder;
  private commit: LoginCommit; private clock: () => number;
  private state: CodexLoginState = new CodexLoginState(); private cancellation?: OAuthCancellation;
  private listeners: Set<(state: CodexLoginState) => void> = new Set<(state: CodexLoginState) => void>();
  constructor(transport: OAuthTransport, decode: TokenDecoder, commit: LoginCommit,
    timer: OAuthTimer = new CodexOAuthTimer(), clock: () => number = (): number => Date.now()) {
    this.transport = transport; this.decode = decode; this.commit = commit; this.timer = timer; this.clock = clock;
  }
  status(): CodexLoginState { return stateCopy(this.state); }
  subscribe(listener: (state: CodexLoginState) => void): () => void {
    this.listeners.add(listener); return (): void => { this.listeners.delete(listener); };
  }
  private publish(state: CodexLoginState): void {
    this.state = stateCopy(state); this.listeners.forEach((listener): void => { try { listener(this.status()); } catch (_) {} });
  }
  private active(cancellation: OAuthCancellation): boolean { return this.cancellation === cancellation && !cancellation.cancelled; }
  cancel(): void {
    this.cancellation?.cancel(); this.cancellation = undefined;
    if (['starting', 'pending', 'completing'].includes(this.state.status))
      this.publish({ status: 'cancelled', verificationUri: '', userCode: '', expiresAt: 0, message: localized($r('app.string.agent_sign_in_canceled_41')), accountId: '' });
  }
  async begin(): Promise<CodexLoginState> {
    if (['starting', 'pending', 'completing'].includes(this.state.status)) return this.status();
    const cancellation = new OAuthCancellation(); this.cancellation = cancellation;
    this.publish({ status: 'starting', verificationUri: '', userCode: '', expiresAt: 0, message: localized($r('app.string.agent_getting_sign_in_code_464')), accountId: '' });
    try {
      const response = await this.transport.post(CODEX_USER_CODE_URL, JSON.stringify({ client_id: CLIENT_ID }), false, cancellation);
      if (!this.active(cancellation)) return this.status();
      if (response.status !== 200) throw new OAuthTransportError(localized($r('app.string.agent_codex_http_error'), response.status));
      const value = JSON.parse(response.body) as DeviceResponse;
      const interval = value.interval === undefined ? 5 : typeof value.interval === 'string' ? Number(value.interval.trim()) : value.interval;
      if (!protocolString(value.device_auth_id, 4096) || !protocolString(value.user_code, 32) ||
        !Number.isFinite(interval) || interval < 0 || interval > 900) throw new Error(localized($r('app.string.agent_invalid_sign_in_code_response_467')));
      this.publish({ status: 'pending', verificationUri: CODEX_DEVICE_URI, userCode: value.user_code!,
        expiresAt: this.clock() + 900000, message: localized($r('app.string.agent_sign_in_and_enter_the_device_code_in_your_468')), accountId: '' });
      this.poll(value.device_auth_id!, value.user_code!, Math.max(1000, interval * 1000), cancellation).catch(() => {});
    } catch (error) {
      if (this.active(cancellation)) this.publish({ status: 'error', verificationUri: '', userCode: '', expiresAt: 0,
        message: error instanceof OAuthTransportError ? error.message : localized($r('app.string.agent_could_not_get_a_codex_sign_in_code_check_469')), accountId: '' });
    }
    return this.status();
  }
  private async poll(deviceId: string, code: string, interval: number, cancellation: OAuthCancellation): Promise<void> {
    const deadline = this.state.expiresAt;
    try {
      while (this.active(cancellation) && this.clock() < deadline) {
        await this.timer.wait(Math.min(interval, deadline - this.clock()), cancellation);
        if (!this.active(cancellation) || this.clock() >= deadline) break;
        let response: OAuthResponse;
        try { response = await this.transport.post(CODEX_DEVICE_TOKEN_URL,
          JSON.stringify({ device_auth_id: deviceId, user_code: code }), false, cancellation); }
        catch (_) { cancellation.check(); interval = Math.max(interval, Math.min(30000, Math.max(5000, interval * 2))); continue; }
        if (!this.active(cancellation)) return;
        if (this.clock() >= deadline) break;
        let value: PollResponse = {};
        try { value = JSON.parse(response.body) as PollResponse; } catch (_) {}
        if (response.status === 200) {
          if (!protocolString(value.authorization_code, 16384) || !protocolString(value.code_verifier, 4096)) throw new Error('invalid');
          this.publish({ status: 'completing', verificationUri: CODEX_DEVICE_URI, userCode: '', expiresAt: deadline,
            message: localized($r('app.string.agent_sign_in_confirmed_saving_securely_470')), accountId: '' });
          const exchangeFields: Record<string, string> = { 'grant_type': 'authorization_code', 'client_id': CLIENT_ID,
            'code': value.authorization_code!, 'code_verifier': value.code_verifier!, 'redirect_uri': CODEX_AUTH_ORIGIN + '/deviceauth/callback' };
          const tokens = await this.exchange(exchangeFields, cancellation);
          try {
            if (!this.active(cancellation)) return;
            const id = await this.commit(tokens, (): boolean => this.active(cancellation));
            if (this.active(cancellation)) this.publish({ status: 'success', verificationUri: '', userCode: '', expiresAt: 0,
              message: localized($r('app.string.agent_signed_in_to_codex_access_is_limited_to_this_471')), accountId: id });
          } finally { clearOAuthCredential(tokens); }
          return;
        }
        const error = typeof value.error === 'string' ? value.error : value.error?.code;
        if (error === 'slow_down' || response.status === 429) { interval = Math.min(900000, interval + 5000); continue; }
        if (error === 'expired_token' || error === 'deviceauth_expired') break;
        if (error === 'access_denied' || error === 'authorization_declined') throw new Error('denied');
        if (response.status === 403 || response.status === 404 || error === 'deviceauth_authorization_pending' || error === 'authorization_pending') continue;
        if (response.status >= 500) { interval = Math.max(interval, Math.min(30000, Math.max(5000, interval * 2))); continue; }
        throw new Error('login failed');
      }
      if (this.active(cancellation)) this.publish({ status: 'expired', verificationUri: '', userCode: '', expiresAt: 0,
        message: localized($r('app.string.agent_sign_in_code_expired_request_a_new_one_472')), accountId: '' });
    } catch (_) {
      if (this.active(cancellation)) this.publish({ status: 'error', verificationUri: '', userCode: '', expiresAt: 0,
        message: localized($r('app.string.agent_codex_sign_in_incomplete_try_again_if_authorization_was_473')), accountId: '' });
    } finally { deviceId = ''; code = ''; }
  }
  private async exchange(fields: Record<string, string>, cancellation: OAuthCancellation): Promise<OAuthCredential> {
    const response = await this.transport.post(CODEX_TOKEN_URL, formBody(fields), true, cancellation);
    cancellation.check();
    if (response.status !== 200) throw new OAuthAuthorizationError(response.status);
    try {
      const value = JSON.parse(response.body) as TokenResponse;
      if (!protocolString(value.access_token, 16384) || !protocolString(value.refresh_token, 16384) ||
        typeof value.expires_in !== 'number' || !Number.isFinite(value.expires_in) || value.expires_in <= 0 || value.expires_in > 366 * 86400)
        throw new Error('invalid');
      const parts = value.access_token!.split('.');
      if (parts.length !== 3 || !/^[a-zA-Z0-9_-]+$/.test(parts[1])) throw new Error('invalid');
      const decoded = this.decode(parts[1]);
      const claims = JSON.parse(decoded) as TokenClaims;
      const accountClaims = JSON.parse(decoded) as Record<string, AccountClaim>;
      if (typeof claims.exp !== 'number' || !Number.isSafeInteger(claims.exp) || claims.exp * 1000 <= this.clock()) throw new Error('invalid');
      return copyOAuthCredential({ access: value.access_token!, refresh: value.refresh_token!,
        expiresAt: Math.floor(Math.min(claims.exp * 1000, this.clock() + value.expires_in * 1000)),
        accountId: accountClaims['https://api.openai.com/auth']?.chatgpt_account_id ?? '' });
    } catch (_) { throw new Error(localized($r('app.string.agent_invalid_codex_sign_in_response_sign_in_again_475'))); }
  }
  async refresh(value: OAuthCredential): Promise<OAuthCredential> {
    try {
      const fields: Record<string, string> = { 'grant_type': 'refresh_token', 'refresh_token': value.refresh, 'client_id': CLIENT_ID };
      const next = await this.exchange(fields, new OAuthCancellation());
      if (next.accountId !== value.accountId) { clearOAuthCredential(next); throw new Error('account changed'); }
      return next;
    } catch (error) {
      if (error instanceof OAuthAuthorizationError || error instanceof OAuthTransportError) throw error as Error;
      throw new Error(localized($r('app.string.agent_could_not_refresh_codex_authorization_check_the_network_or_476')));
    }
  }
}
