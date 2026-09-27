import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { mkdtemp, writeFile, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';
import { execFile } from 'node:child_process';
import { X509Certificate, sign } from 'node:crypto';
import { HuaweiJwsVerifier } from '../src/huawei.mjs';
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
  const verifier = new HuaweiJwsVerifier(root, { openssl });
  const valid = await jwt('leaf'); assert.deepEqual(await verifier.verify(valid), { fixture: true });
  assert.deepEqual(await verifier.verify(valid), { fixture: true }); // cached chain still verifies each signature
  const parts = valid.split('.'); parts[1] = Buffer.from('{"fixture":false}').toString('base64url');
  await assert.rejects(verifier.verify(parts.join('.')), /签名校验失败/);
  await assert.rejects(verifier.verify(await jwt('leaf', { alg: 'none' })));
  await assert.rejects(verifier.verify(await jwt('wrong')), /证书校验失败/);
  await assert.rejects(new HuaweiJwsVerifier(intermediate, { openssl }).verify(valid), /不受信任/);
  await assert.rejects(new HuaweiJwsVerifier(root, { openssl, clock: () => Date.now() + 3 * 86400_000 }).verify(valid), /已过期/);
});
