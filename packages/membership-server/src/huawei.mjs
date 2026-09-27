import { X509Certificate, createHash, sign, verify } from 'node:crypto';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { MembershipError, requireValue } from './store.mjs';
const exec = promisify(execFile);
const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url');

export function merchantToken(config, body, now = Date.now()) {
  const time = Math.floor(now / 1000);
  const input = encode({ alg: 'ES256', typ: 'JWT', kid: config.keyId }) + '.' + encode({
    iss: config.issuerId, aud: 'iap-v1', iat: time, exp: time + 300, aid: config.appId,
    digest: createHash('sha256').update(body).digest('hex') });
  return input + '.' + sign('sha256', Buffer.from(input), { key: config.privateKey, dsaEncoding: 'ieee-p1363' }).toString('base64url');
}

/** Pinned Huawei root + PKIX path validation + Huawei IAP leaf extension + ES256 signature. */
export class HuaweiJwsVerifier {
  constructor(rootPem, { openssl = 'openssl', clock = Date.now } = {}) {
    this.root = new X509Certificate(rootPem); this.openssl = openssl; this.clock = clock;
    this.cache = new Map();
  }
  async verify(jws) {
    requireValue(typeof jws === 'string' && jws.length < 100_000, 'INVALID_SIGNATURE', '订单签名无效');
    const parts = jws.split('.');
    requireValue(parts.length === 3 && parts.every(p => /^[A-Za-z0-9_-]+$/.test(p)), 'INVALID_SIGNATURE', '订单签名无效');
    let header, payload, chain;
    try { header = JSON.parse(Buffer.from(parts[0], 'base64url')); payload = JSON.parse(Buffer.from(parts[1], 'base64url'));
      requireValue(header.alg === 'ES256' && header.typ === 'JWT' && !header.crit && header.x5c?.length === 3,
        'INVALID_SIGNATURE', '订单签名算法无效');
      chain = header.x5c.map(c => new X509Certificate(Buffer.from(c, 'base64')));
    } catch { throw new MembershipError('INVALID_SIGNATURE', '订单签名格式无效'); }
    requireValue(chain[2].fingerprint256 === this.root.fingerprint256 && !chain[0].ca && chain[1].ca,
      'INVALID_SIGNATURE', '订单证书不受信任');
    const now = this.clock();
    requireValue([...chain, this.root].every(c => Date.parse(c.validFrom) <= now && Date.parse(c.validTo) > now),
      'INVALID_SIGNATURE', '订单签名证书已过期');
    const cacheKey = chain.map(c => c.fingerprint256).join(':');
    if (!this.cache.has(cacheKey)) {
      const dir = await mkdtemp(join(tmpdir(), 'agentgo-iap-'));
      try {
        await Promise.all(['leaf', 'intermediate', 'root'].map((name, i) => writeFile(join(dir, name + '.pem'), chain[i].toString(), { mode: 0o600 })));
        await exec(this.openssl, ['verify', '-x509_strict', '-purpose', 'any', '-attime', String(Math.floor(now / 1000)),
          '-CAfile', join(dir, 'root.pem'), '-untrusted', join(dir, 'intermediate.pem'), join(dir, 'leaf.pem')], { timeout: 5000 });
        const { stdout } = await exec(this.openssl, ['x509', '-in', join(dir, 'leaf.pem'), '-noout', '-text'], { timeout: 5000 });
        requireValue(/^\s+1\.3\.6\.1\.4\.1\.2011\.2\.415\.1\.1:\s*$/m.test(stdout), 'INVALID_SIGNATURE', '证书不是华为 IAP 签名证书');
        if (this.cache.size > 32) this.cache.clear(); this.cache.set(cacheKey, true);
      } catch { throw new MembershipError('INVALID_SIGNATURE', '订单证书校验失败'); }
      finally { await rm(dir, { recursive: true, force: true }); }
    }
    const key = chain[0].publicKey;
    requireValue(key.asymmetricKeyType === 'ec' && key.asymmetricKeyDetails?.namedCurve === 'prime256v1' &&
      verify('sha256', Buffer.from(parts[0] + '.' + parts[1]), { key, dsaEncoding: 'ieee-p1363' }, Buffer.from(parts[2], 'base64url')),
    'INVALID_SIGNATURE', '订单签名校验失败');
    return payload;
  }
}

export class HuaweiGateway {
  constructor(config, verifier, { request = fetch, clock = Date.now } = {}) {
    this.config = config; this.verifier = verifier; this.request = request; this.clock = clock;
  }
  async json(url, options) {
    const response = await this.request(url, { ...options, redirect: 'error', signal: AbortSignal.timeout(15_000) });
    if (!response.ok) throw new MembershipError('HUAWEI_UNAVAILABLE', '华为服务暂时不可用，请稍后重试', 502);
    const text = await response.text();
    requireValue(text.length < 1024 * 1024, 'HUAWEI_UNAVAILABLE', '华为服务响应异常', 502);
    return JSON.parse(text);
  }
  async identity(idToken, nonce) {
    const claims = await this.json('https://oauth-login.cloud.huawei.com/oauth2/v3/tokeninfo', {
      method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ id_token: idToken }).toString() });
    const now = this.clock() / 1000;
    requireValue(claims.iss === 'https://accounts.huawei.com' && claims.aud === this.config.clientId &&
      (!claims.azp || claims.azp === this.config.clientId) && Number(claims.exp) > now &&
      Number(claims.iat) <= now + 60 && claims.nonce === nonce && typeof claims.sub === 'string' && claims.sub.length > 0,
    'INVALID_LOGIN', '华为账号验证失败，请重新登录', 401);
    return claims.sub;
  }
  async call(path, data) {
    const body = JSON.stringify(data);
    const result = await this.json('https://iap.cloud.huawei.com' + path, { method: 'POST', body,
      headers: { 'content-type': 'application/json;charset=UTF-8', authorization: 'Bearer ' + merchantToken(this.config, body, this.clock()) } });
    requireValue(result.responseCode === '0', 'HUAWEI_UNAVAILABLE', '订单暂时无法核验，请稍后恢复购买', 502);
    return result;
  }
  verify(jws) { return this.verifier.verify(jws); }
  async finish(purchase) {
    await this.call((purchase.type === 2 ? '/subscription' : '/order') + '/harmony/v1/application/purchase/shipped/confirm',
      { purchaseToken: purchase.token, purchaseOrderId: purchase.orderId });
  }
  async current(type, token, orderId) {
    const result = await this.call(type === 2 ? '/subscription/harmony/v1/application/subscription/status/query' :
      '/order/harmony/v1/application/order/status/query', { purchaseToken: token, purchaseOrderId: orderId });
    return this.verify(type === 2 ? result.jwsSubGroupStatus : result.jwsPurchaseOrder);
  }
}
