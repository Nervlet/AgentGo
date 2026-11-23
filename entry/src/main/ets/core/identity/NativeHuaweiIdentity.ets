import { common, bundleManager } from '@kit.AbilityKit';
import { authentication } from '@kit.AccountKit';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { IdentityClaims, IdentityDriver, IdentityReply, IdentityVerificationError, IdentityConfigurationError, parseHuaweiToken } from './HuaweiIdentity';

interface HuaweiJwk { kid: string; kty: string; use?: string; alg?: string; n: string; e: string; }
interface HuaweiJwks { keys: HuaweiJwk[]; }
interface ApplicationIdentity { appId: string; packageName: string; clientId?: string; }
const CERTS_URL: string = 'https://oauth-login.cloud.huawei.com/oauth2/v3/certs';
function bytes(value: string): Uint8Array {
  if (!/^[A-Za-z0-9_-]+$/.test(value)) throw new IdentityVerificationError();
  const base64 = value.replace(/-/g, '+').replace(/_/g, '/');
  return new util.Base64Helper().decodeSync(base64 + '='.repeat((4 - base64.length % 4) % 4));
}
function decode(value: string): string { return new util.TextDecoder('utf-8', { fatal: true }).decodeToString(bytes(value)); }
function integer(value: Uint8Array): bigint {
  return BigInt('0x' + Array.from(value).map((byte: number): string => byte.toString(16).padStart(2, '0')).join(''));
}
/** Native SDK authorization and local verification against Huawei's fixed public-key endpoint. */
export class NativeHuaweiIdentity implements IdentityDriver {
  private clientId: string;
  private keys: HuaweiJwk[] = [];
  private keysAt: number = 0;
  private downloading?: Promise<HuaweiJwk[]>;
  private context: common.UIAbilityContext;
  constructor(context: common.UIAbilityContext) {
    this.context = context;
    const info = JSON.parse(new util.TextDecoder('utf-8', { fatal: true })
      .decodeToString(context.resourceManager.getRawFileContentSync('app-identity.json'))) as ApplicationIdentity;
    if (!info.appId || info.packageName !== context.applicationInfo.name) throw new IdentityConfigurationError();
    const bundle = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_HAP_MODULE);
    const metadata = bundle.hapModulesInfo.find((module) => module.name === 'entry')?.metadata;
    this.clientId = metadata?.find((entry) => entry.name === 'client_id')?.value ?? info.clientId ?? info.appId;
    if (!/^[0-9A-Za-z._-]{1,200}$/.test(this.clientId)) throw new IdentityConfigurationError();
  }
  async authorize(interactive: boolean, state: string, nonce: string): Promise<IdentityReply> {
    if (!canIUse('SystemCapability.AuthenticationServices.HuaweiID.Auth')) throw new IdentityConfigurationError();
    const request = new authentication.HuaweiIDProvider().createAuthorizationWithHuaweiIDRequest();
    request.scopes = ['openid']; request.permissions = ['idtoken']; request.forceAuthorization = interactive;
    request.state = state; request.nonce = nonce; request.idTokenSignAlgorithm = authentication.IdTokenSignAlgorithm.RS256;
    const response = await new authentication.AuthenticationController(this.context).executeRequest(request) as
      authentication.AuthorizationWithHuaweiIDResponse;
    return { state: response.state, idToken: response.data?.idToken,
      openID: response.data?.openID, unionID: response.data?.unionID };
  }
  private async downloadKeys(): Promise<HuaweiJwk[]> {
    const session = rcp.createSession();
    const data = new Uint8Array(65536); let size = 0; let exceeded = false;
    try {
      const response = await session.fetch(new rcp.Request(CERTS_URL, 'GET', { 'Accept': 'application/json' },
        undefined, undefined, undefined, { proxy: 'no-proxy',
          transfer: { autoRedirect: false, timeout: { connectMs: 10000, transferMs: 15000 } },
          tracing: { verbose: false, httpEventsHandler: { onDataReceive: (chunk: ArrayBuffer): void => {
            if (size + chunk.byteLength > data.length) { exceeded = true; session.cancel(); return; }
            if (!exceeded) { data.set(new Uint8Array(chunk), size); size += chunk.byteLength; }
          } } } }));
      if (response.statusCode !== 200 || exceeded) throw new IdentityVerificationError();
      const result = JSON.parse(new util.TextDecoder('utf-8', { fatal: true }).decodeToString(data.subarray(0, size))) as HuaweiJwks;
      if (!Array.isArray(result.keys) || result.keys.length < 1 || result.keys.length > 16) throw new IdentityVerificationError();
      this.keys = result.keys; this.keysAt = Date.now(); return this.keys;
    } finally { data.fill(0); session.close(); }
  }
  private async loadKeys(force: boolean): Promise<HuaweiJwk[]> {
    if (!force && this.keys.length && Date.now() >= this.keysAt && Date.now() - this.keysAt < 86400000) return this.keys;
    if (!this.downloading) this.downloading = this.downloadKeys();
    try { return await this.downloading; } finally { this.downloading = undefined; }
  }
  async verify(token: string, nonce: string): Promise<IdentityClaims> {
    let parsed = parseHuaweiToken(token, nonce, this.clientId, decode, Date.now());
    let keys = await this.loadKeys(false);
    if (!keys.some((key: HuaweiJwk) => key.kid === parsed.header.kid)) keys = await this.loadKeys(true);
    const matches = keys.filter((key: HuaweiJwk) => key.kid === parsed.header.kid);
    const key = matches[0];
    if (matches.length !== 1 || key.kty !== 'RSA' || key.use !== undefined && key.use !== 'sig' ||
      key.alg !== undefined && key.alg !== 'RS256' || typeof key.n !== 'string' || key.n.length > 700 || key.e !== 'AQAB')
      throw new IdentityVerificationError();
    const modulus = bytes(key.n);
    if (![256,384,512].includes(modulus.length) || !(modulus[0] & 128)) throw new IdentityVerificationError();
    const params: cryptoFramework.RSACommonParamsSpec = {
      algName: 'RSA', specType: cryptoFramework.AsyKeySpecType.COMMON_PARAMS_SPEC, n: integer(modulus) };
    const spec: cryptoFramework.RSAPubKeySpec = {
      algName: 'RSA', specType: cryptoFramework.AsyKeySpecType.PUBLIC_KEY_SPEC, params, pk: integer(bytes(key.e)) };
    const publicKey = await cryptoFramework.createAsyKeyGeneratorBySpec(spec).generatePubKey();
    const verifier = cryptoFramework.createVerify('RSA' + (modulus.length * 8) + '|PKCS1|SHA256');
    await verifier.init(publicKey);
    if (!await verifier.verify({ data: new util.TextEncoder().encodeInto(parsed.signed) }, { data: bytes(parsed.signature) }))
      throw new IdentityVerificationError();
    // Time is checked again after the network/crypto awaits, never only before verification.
    parsed = parseHuaweiToken(token, nonce, this.clientId, decode, Date.now());
    return { subject: parsed.claims.sub, openID: parsed.claims.openid, expiresAt: parsed.claims.exp * 1000 };
  }
}
