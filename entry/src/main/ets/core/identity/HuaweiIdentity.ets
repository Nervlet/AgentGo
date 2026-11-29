import { localized } from '../../shared/i18n/Localization';

export type IdentityPhase = 'signedOut' | 'checking' | 'signingIn' | 'signedIn';
type IdentityProblem = 'network' | 'configuration' | 'verification' | 'unavailable' | 'storage';
export type IdentityFailure = '' | IdentityProblem;
export type IdentitySendResult = 'ready' | 'signIn' | 'cancelled' | IdentityProblem;
export type IdentityEntry = 'welcome' | 'restoring' | 'workbench';
export interface IdentityView { phase: IdentityPhase; failure: IdentityFailure; entry: IdentityEntry; }
export interface IdentityClaims { subject: string; openID: string; expiresAt: number; }
export interface IdentityReply { state?: string; idToken?: string; openID?: string; unionID?: string; }
export interface IdentityDriver {
  authorize: (interactive: boolean, state: string, nonce: string) => Promise<IdentityReply>;
  verify: (token: string, nonce: string) => Promise<IdentityClaims>;
}
export interface IdentityClock { now: () => number; monotonic: () => number; }
export interface IdentityConsent { read: () => boolean; write: (enabled: boolean) => void; }
export class IdentityError extends Error {
  code: string = 'APP_SIGN_IN_REQUIRED';
  constructor() { super(localized($r('app.string.identity_required'))); }
}
export class IdentityVerificationError extends Error {}
export class IdentityConfigurationError extends Error {}
export class IdentityStorageError extends Error {}
export function identityFailureText(failure: IdentityFailure): string {
  switch (failure) {
    case 'network': return localized($r('app.string.identity_network_failed'));
    case 'configuration': return localized($r('app.string.identity_configuration_failed'));
    case 'verification': return localized($r('app.string.identity_verification_failed'));
    case 'unavailable': return localized($r('app.string.identity_unavailable'));
    case 'storage': return localized($r('app.string.identity_storage_failed'));
    default: return '';
  }
}
export interface HuaweiJwtHeader { alg: string; kid: string; crit?: string[]; }
export interface HuaweiJwtClaims {
  iss: string; aud: string; azp?: string; sub: string; openid: string; nonce: string; exp: number; iat: number;
}
export interface HuaweiTokenParts { header: HuaweiJwtHeader; claims: HuaweiJwtClaims; signed: string; signature: string; }
/** Parse only the fixed Account Kit signing contract. A parsed JWT is never a verified login. */
export function parseHuaweiToken(token: string, nonce: string, clientId: string,
  decode: (value: string) => string, now: number): HuaweiTokenParts {
  if (!nonce || !clientId) throw new IdentityVerificationError();
  const parts = token.split('.');
  if (token.length > 8192 || parts.length !== 3 || parts.some((part: string) => !/^[A-Za-z0-9_-]+$/.test(part)))
    throw new IdentityVerificationError();
  let header: HuaweiJwtHeader;
  let claims: HuaweiJwtClaims;
  try { header = JSON.parse(decode(parts[0])) as HuaweiJwtHeader; claims = JSON.parse(decode(parts[1])) as HuaweiJwtClaims; }
  catch (_) { throw new IdentityVerificationError(); }
  if (!header || header.alg !== 'RS256' || typeof header.kid !== 'string' || !header.kid || header.kid.length > 200 ||
    header.crit !== undefined || !claims || claims.iss !== 'https://accounts.huawei.com' || claims.aud !== clientId ||
    (claims.azp !== undefined && claims.azp !== clientId) || claims.nonce !== nonce ||
    typeof claims.sub !== 'string' || !claims.sub || claims.sub.length > 256 ||
    typeof claims.openid !== 'string' || !claims.openid || claims.openid.length > 256 ||
    !Number.isSafeInteger(claims.exp) || !Number.isSafeInteger(claims.iat) ||
    claims.iat <= 0 || claims.iat * 1000 > now + 60000 || claims.exp <= claims.iat ||
    claims.exp * 1000 <= now + 30000 || claims.exp * 1000 > now + 86400000)
    throw new IdentityVerificationError();
  return { header, claims, signed: parts[0] + '.' + parts[1], signature: parts[2] };
}

/** Device-local authorization; launch routing is distinct from background credential refresh. */
export class HuaweiIdentity {
  private view: IdentityView = { phase: 'signedOut', failure: '', entry: 'welcome' };
  private epoch: number = 0;
  private generation: number = 0;
  private subject: string = '';
  private expiresAt: number = 0;
  private deadline: number = 0;
  private active: boolean = true;
  private closed: boolean = false;
  private consented: boolean = false;
  private reauthorizationRequired: boolean = false;
  private pending?: Promise<void>;
  private interactivePending: boolean = false;
  private timer: number = -1;
  private driver: IdentityDriver;
  private consent: IdentityConsent;
  private clock: IdentityClock;
  private random: () => string;
  private changed: (view: IdentityView) => void;
  constructor(driver: IdentityDriver, consent: IdentityConsent, clock: IdentityClock,
    random: () => string, changed: (view: IdentityView) => void) {
    this.driver = driver; this.consent = consent; this.clock = clock; this.random = random; this.changed = changed;
    try {
      this.consented = consent.read();
      if (this.consented) this.view = { phase: 'checking', failure: '', entry: 'restoring' };
    } catch (_) { this.view.failure = 'storage'; }
  }
  snapshot(): IdentityView { return { phase: this.view.phase, failure: this.view.failure, entry: this.view.entry }; }
  private publish(phase: IdentityPhase, failure: IdentityFailure = '', entry: IdentityEntry = this.view.entry): void {
    this.view = { phase, failure, entry }; this.changed(this.snapshot());
  }
  private valid(): boolean {
    return !this.closed && !!this.subject && this.clock.now() < this.expiresAt && this.clock.monotonic() < this.deadline;
  }
  access(): () => void {
    if (!this.valid()) throw new IdentityError();
    const epoch = this.epoch;
    return (): void => { if (epoch !== this.epoch || !this.valid()) throw new IdentityError(); };
  }
  private stopTimer(): void { if (this.timer !== -1) clearTimeout(this.timer); this.timer = -1; }
  private invalidate(): void { this.epoch++; this.subject = ''; this.expiresAt = 0; this.deadline = 0; }
  private remaining(): number { return Math.min(this.expiresAt - this.clock.now(), this.deadline - this.clock.monotonic()); }
  private scheduleExpiry(): void {
    this.stopTimer();
    if (!this.subject) return;
    this.timer = setTimeout((): void => {
      this.timer = -1; this.invalidate();
      this.publish('signedOut', this.view.failure);
    }, Math.max(1, this.remaining()));
  }
  private scheduleRefresh(): void {
    this.stopTimer();
    this.timer = setTimeout((): void => {
      this.timer = -1;
      if (this.active) this.authenticate(false); else this.scheduleExpiry();
    }, Math.max(1, this.remaining() - 30000));
  }
  foreground(active: boolean): void {
    this.active = active;
    if (active && this.consented && !this.pending && !this.closed) this.authenticate(false);
  }
  async restoreForSend(): Promise<IdentitySendResult> {
    if (!this.active || this.closed || this.interactivePending) return 'cancelled';
    if (this.valid()) return 'ready';
    if (!this.pending && (!this.consented || this.reauthorizationRequired)) return 'signIn';
    const operation = this.pending ?? this.authenticate(false);
    const generation = this.generation;
    const finished = await new Promise<boolean>((resolve) => {
      // Bound the send wait without cancelling the shared foreground refresh.
      const timer = setTimeout(() => resolve(false), 25000);
      operation.then(() => { clearTimeout(timer); resolve(true); }, () => { clearTimeout(timer); resolve(false); });
    });
    if (!this.active || this.closed || generation !== this.generation) return 'cancelled';
    if (!finished) return 'network';
    if (this.valid()) return 'ready';
    if (this.reauthorizationRequired) return 'signIn';
    return this.view.failure || 'cancelled';
  }
  async signIn(): Promise<void> {
    if (this.valid() || this.closed) return;
    if (this.pending) return this.pending;
    await this.authenticate(true);
  }
  cancelSignIn(): void {
    if (!this.interactivePending) return;
    this.generation++; this.pending = undefined; this.interactivePending = false;
    this.publish(this.valid() ? 'signedIn' : 'signedOut');
  }
  signOut(): void {
    this.generation++; this.pending = undefined; this.interactivePending = false;
    this.invalidate(); this.consented = false; this.reauthorizationRequired = false; this.stopTimer();
    this.publish('signedOut', '', 'welcome');
    try { this.consent.write(false); } catch (_) { this.publish('signedOut', 'storage'); }
  }
  private authenticate(interactive: boolean): Promise<void> {
    if (this.pending || this.closed) return this.pending ?? Promise.resolve();
    const generation = ++this.generation;
    this.interactivePending = interactive;
    const retained = this.valid();
    if (retained) this.scheduleExpiry(); else { this.stopTimer(); this.invalidate(); }
    this.publish(retained ? 'signedIn' : interactive ? 'signingIn' : 'checking');
    const operation = Promise.resolve().then(async (): Promise<void> => {
      if (generation !== this.generation || this.closed) return;
      try {
        const state = this.random(); const nonce = this.random();
        const reply = await this.driver.authorize(interactive, state, nonce);
        if (generation !== this.generation || this.closed) return;
        if (reply.state !== state || !reply.idToken) throw new IdentityVerificationError();
        const claims = await this.driver.verify(reply.idToken, nonce); reply.idToken = '';
        if (generation !== this.generation || this.closed) return;
        if (reply.openID !== claims.openID || reply.unionID !== claims.subject || claims.expiresAt <= this.clock.now() + 30000)
          throw new IdentityVerificationError();
        if (interactive) {
          try { this.consent.write(true); } catch (_) { throw new IdentityStorageError(); }
        }
        if (this.subject !== claims.subject) this.epoch++;
        this.subject = claims.subject; this.consented = true; this.reauthorizationRequired = false; this.expiresAt = claims.expiresAt;
        this.deadline = this.clock.monotonic() + Math.min(3600000, claims.expiresAt - this.clock.now());
        this.publish('signedIn', '', 'workbench'); this.scheduleRefresh();
      } catch (error) {
        if (generation !== this.generation || this.closed) return;
        const code = (error as BusinessFailure).code;
        const needsSignIn = code === 1001502001 || code === 1001502002;
        this.reauthorizationRequired = needsSignIn;
        const failure: IdentityFailure = needsSignIn ? '' : error instanceof IdentityVerificationError ? 'verification' :
          error instanceof IdentityStorageError ? 'storage' : error instanceof IdentityConfigurationError ||
          [1001500001,1001500003,1001502003,1001502014].includes(code ?? 0) ? 'configuration' :
          code === 801 ? 'unavailable' : 'network';
        const revoked = needsSignIn || failure === 'verification';
        if (revoked) { this.stopTimer(); this.invalidate(); }
        if (!revoked && this.valid()) { this.publish('signedIn'); return; }
        this.stopTimer(); this.invalidate();
        const entry = this.view.entry === 'restoring' ? (!revoked && failure === 'network' ? 'workbench' : 'welcome') : this.view.entry;
        this.publish('signedOut', code === 1001502012 ? '' : failure, entry);
      }
    });
    this.pending = operation;
    operation.finally((): void => {
      if (this.pending === operation) { this.pending = undefined; this.interactivePending = false; }
    });
    return operation;
  }
  dispose(): void { this.closed = true; this.generation++; this.invalidate(); this.stopTimer(); }
}
interface BusinessFailure { code?: number; }
