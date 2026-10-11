import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { mkdtemp, writeFile, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';
import { execFile } from 'node:child_process';
import { X509Certificate, createPublicKey, sign, verify } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
import { TextEncoder, TextDecoder } from 'node:util';
const models = loadEts('entry/src/main/ets/core/membership/MembershipModels.ets');
const exec = promisify(execFile);
const brew = '/opt/homebrew/opt/openssl@3/bin/openssl';
const openssl = process.env.NERVLET_TEST_OPENSSL ? join(process.env.NERVLET_TEST_OPENSSL, 'bin/openssl') : existsSync(brew) ? brew : 'openssl';

test('real ES256 and PKIX validation: rejects tampering, foreign root, missing IAP OID and expired chain', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'agentgo-cert-test-')); t.after(() => rm(dir, { recursive: true, force: true }));
  const run = args => exec(openssl, args, { cwd: dir, timeout: 10000 });
  const rootExtensions = 'basicConstraints=critical,CA:TRUE,pathlen:1\nkeyUsage=critical,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid:always';
  await writeFile(join(dir, 'root.cnf'), '[req]\ndistinguished_name=dn\nx509_extensions=ext\n[dn]\n[ext]\n' + rootExtensions);
  await run(['req', '-new', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256', '-nodes', '-keyout', 'root.key',
    '-out', 'root.pem', '-days', '2', '-subj', '/CN=AgentGo Test Root', '-config', 'root.cnf']);
  for (const name of ['intermediate', 'leaf', 'wrong']) {
    await run(['req', '-new', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256', '-nodes', '-keyout', name + '.key', '-out', name + '.csr', '-subj', '/CN=AgentGo Test ' + name]);
    const ca = name === 'intermediate' ? 'root' : 'intermediate';
    const extensions = name === 'intermediate' ? 'basicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign' :
      'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature' + (name === 'leaf' ? '\n1.3.6.1.4.1.2011.2.415.1.1=ASN1:NULL' : '');
    await writeFile(join(dir, name + '.ext'), extensions + '\nsubjectKeyIdentifier=hash\nauthorityKeyIdentifier=keyid:always\n');
    await run(['x509', '-req', '-in', name + '.csr', '-CA', ca + '.pem', '-CAkey', ca + '.key', '-CAcreateserial', '-out', name + '.pem', '-days', '1', '-extfile', name + '.ext']);
  }
  const root = await readFile(join(dir, 'root.pem')), intermediate = await readFile(join(dir, 'intermediate.pem'));
  async function jwt(name, changes = {}) {
    const leaf = await readFile(join(dir, name + '.pem'));
    const header = { alg: 'ES256', typ: 'JWT', x5c: [leaf, intermediate, root].map(c => new X509Certificate(c).raw.toString('base64')), ...changes };
    const input = Buffer.from(JSON.stringify(header)).toString('base64url') + '.' + Buffer.from('{"fixture":true}').toString('base64url');
    return input + '.' + sign('sha256', Buffer.from(input), { key: await readFile(join(dir, name + '.key')), dsaEncoding: 'ieee-p1363' }).toString('base64url');
  }
  // Run the production ArkTS verifier, with native crypto/certificate APIs backed by OpenSSL on the host.
  // Real device API acceptance is a separate check.
  const util = {
    Base64Helper: class { decodeSync(value) { return new Uint8Array(Buffer.from(value, 'base64')); } },
    TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value); } },
    TextDecoder: class { decodeToString(value) { return new TextDecoder().decode(value); } }
  };
  const asnDate = text => Date.parse(text.replace(/^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})Z$/, '$1-$2-$3T$4:$5:$6Z'));
  const cert = {
    EncodingFormat: { FORMAT_DER: 0 }, KeyUsageType: { KEYUSAGE_DIGITAL_SIGNATURE: 0 }, ExtensionOidType: { EXTENSION_OID_TYPE_UNCRITICAL: 2 },
    createX509Cert: async ({ data }) => {
      const native = new X509Certificate(data);
      const name = [root, intermediate, await readFile(join(dir, 'leaf.pem')), await readFile(join(dir, 'wrong.pem'))]
        .findIndex(value => new X509Certificate(value).fingerprint256 === native.fingerprint256);
      return {
        native, getBasicConstraints: () => native.ca ? 0 : -1,
        checkValidityWithDate(date) { assert.ok(Number.isFinite(asnDate(date))); if (asnDate(date) < Date.parse(native.validFrom) || asnDate(date) >= Date.parse(native.validTo)) throw new Error('expired'); },
        getPublicKey: () => ({ getEncoded: () => ({ data: native.publicKey.export({ type: 'spki', format: 'der' }) }) }),
        getExtensionsObject: () => ({ getOidList: () => ({ data: name === 2 ? [new TextEncoder().encode('1.3.6.1.4.1.2011.2.415.1.1\0')] : [] }) })
      };
    },
    createX509CertChain: chain => ({ async validate(params) {
      assert.equal(params.trustAnchors.length, 1); assert.equal(params.trustSystemCa, undefined); assert.equal(params.allowDownloadIntermediateCa, undefined);
      assert.equal(params.trustAnchors[0].CACert.native.fingerprint256, new X509Certificate(root).fingerprint256);
      await writeFile(join(dir, 'verify-leaf.pem'), chain[0].native.toString());
      await writeFile(join(dir, 'verify-intermediate.pem'), chain[1].native.toString());
      await run(['verify', '-x509_strict', '-purpose', 'any', '-attime', String(asnDate(params.date) / 1000), '-CAfile', 'root.pem', '-untrusted', 'verify-intermediate.pem', 'verify-leaf.pem']);
    } })
  };
  const importedKeys = new WeakSet();
  const cryptoFramework = { createAsyKeyGenerator(algorithm) {
    assert.equal(algorithm, 'ECC256');
    return { async convertKey(encoded, privateKey) {
      assert.equal(privateKey, null);
      const pubKey = createPublicKey({ key: Buffer.from(encoded.data), type: 'spki', format: 'der' });
      importedKeys.add(pubKey); return { pubKey };
    } };
  }, createVerify(algorithm) {
    assert.equal(algorithm, 'ECC256|SHA256'); let key;
    return { init: async value => { assert.ok(importedKeys.has(value), 'verification requires a CryptoFramework key'); key = value; },
      verify: async (input, signature) => verify('sha256', input.data, key, signature.data) };
  } };
  const dependencies = { '@kit.ArkTS': { util }, '@kit.DeviceCertificateKit': { cert }, '@kit.CryptoArchitectureKit': { cryptoFramework }, './MembershipModels': models };
  const { HuaweiJwsVerifier, joseToDer } = loadEts('entry/src/main/ets/core/membership/HuaweiJwsVerifier.ets', dependencies);
  const rootDer = new Uint8Array(new X509Certificate(root).raw);
  const verifier = new HuaweiJwsVerifier(rootDer);
  const valid = await jwt('leaf'); assert.deepEqual(JSON.parse(await verifier.verify(valid)), { fixture: true });
  const parts = valid.split('.'); parts[1] = Buffer.from('{"fixture":false}').toString('base64url');
  await assert.rejects(verifier.verify(parts.join('.')), /签名校验失败/);
  for (const changes of [{ alg: 'none' }, { typ: 'other' }, { crit: ['b64'] }, { x5c: [] }]) await assert.rejects(verifier.verify(await jwt('leaf', changes)));
  await assert.rejects(verifier.verify(await jwt('wrong')), /签名校验失败/);
  await assert.rejects(new HuaweiJwsVerifier(new Uint8Array(new X509Certificate(intermediate).raw)).verify(valid), /签名校验失败/);
  const FutureDate = class extends Date { constructor() { super(Date.now() + 3 * 86400_000); } };
  const future = loadEts('entry/src/main/ets/core/membership/HuaweiJwsVerifier.ets', dependencies, { Date: FutureDate });
  await assert.rejects(new future.HuaweiJwsVerifier(rootDer).verify(valid), /签名校验失败/);
  // Exercise sign-bit padding and leading-zero trimming against Node's independent P1363 verifier.
  for (let i = 0; i < 32; i++) {
    const input = Buffer.from('DER test ' + i), key = await readFile(join(dir, 'leaf.key'));
    const raw = sign('sha256', input, { key, dsaEncoding: 'ieee-p1363' });
    assert.equal(verify('sha256', input, key, joseToDer(new Uint8Array(raw))), true);
  }
  assert.throws(() => joseToDer(new Uint8Array(63)));
});
