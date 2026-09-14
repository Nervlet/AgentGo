import assert from 'node:assert/strict';
import { test } from 'node:test';
import { createHash } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
const { parseHostProfile } = loadEts('entry/src/main/ets/core/ssh/HostProfile.ets');
const draft = { name: 'Dev', hostname: 'dev.example', username: 'developer', port: '22', authentication: 'password' };
test('SSH profile validation accepts IPv4, IPv6 and DNS and rejects malformed endpoint/port fields', () => {
  for (const hostname of ['127.0.0.1', 'dev.example', '2001:db8::1'])
    assert.equal(parseHostProfile({ ...draft, hostname }, 'id').hostname, hostname);
  for (const hostname of ['ssh://dev.example', 'dev example', 'dev\u0000host'])
    assert.throws(() => parseHostProfile({ ...draft, hostname }, 'id'));
  for (const port of ['0', '65536', '22.5', 'invalid']) assert.throws(() => parseHostProfile({ ...draft, port }, 'id'));
  assert.throws(() => parseHostProfile({ ...draft, username: 'a b' }, 'id'));
});
function harness() {
  const records = new Map(); let failFlush = false;
  const storage = {
    async get(key, fallback) { return records.get(key) ?? fallback; },
    async put(key, value) { assert.ok(key.length <= 80); assert.ok(value.length < 8192); records.set(key, value); },
    async flush() { if (failFlush) throw Error('disk full'); }
  };
  const { KnownHostsStore } = loadEts('entry/src/main/ets/core/ssh/KnownHostsStore.ets', {
    '@kit.ArkData': { preferences: { getPreferences: async () => storage } },
    '@kit.ArkTS': { util: { TextEncoder } },
    '@kit.CryptoArchitectureKit': { cryptoFramework: { createMd(name) {
      assert.equal(name, 'SHA256'); const digest = createHash('sha256');
      return { async update({ data }) { digest.update(data); }, async digest() { return { data: digest.digest() }; } };
    } } }
  });
  return { store: new KnownHostsStore({}), records, fail(value) { failFlush = value; } };
}
// SDK TextEncoder.encodeInto returns a fresh byte array.
class TextEncoder { encodeInto(text) { return Buffer.from(text, 'utf8'); } }
const fingerprint = 'SHA256:' + 'a'.repeat(43);
test('trust records handle many long endpoints without exceeding Preferences limits or mixing ports', async () => {
  const h = harness();
  await Promise.all(Array.from({ length: 100 }, (_, i) => h.store.put('[' + 'd'.repeat(240) + ']:' + (22 + i), fingerprint)));
  assert.equal(h.records.size, 100);
  assert.equal(await h.store.get('[' + 'd'.repeat(240) + ']:22'), fingerprint);
  assert.equal(await h.store.get('[' + 'd'.repeat(240) + ']:2222'), '');
});
test('a failed flush cannot silently become trusted on the next connection; explicit retry recovers', async () => {
  const h = harness(); h.fail(true);
  await assert.rejects(h.store.put('[dev]:22', fingerprint));
  await assert.rejects(h.store.get('[dev]:22'));
  h.fail(false); await h.store.put('[dev]:22', fingerprint);
  assert.equal(await h.store.get('[dev]:22'), fingerprint);
});
test('damaged or mismatched trust records fail closed', async () => {
  const h = harness(); await h.store.put('[dev]:22', fingerprint);
  const key = [...h.records.keys()][0]; h.records.set(key, '{broken'); await assert.rejects(h.store.get('[dev]:22'));
  h.records.set(key, JSON.stringify({ endpoint: '[other]:22', fingerprint })); await assert.rejects(h.store.get('[dev]:22'));
  await assert.rejects(h.store.put('[dev]:22', 'invalid'));
});
