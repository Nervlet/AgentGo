import test from 'node:test';
import assert from 'node:assert/strict';
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';

const { SettingsDraftStore } = loadEts('entry/src/main/ets/core/storage/SettingsDraftStore.ets', {}, { setTimeout, clearTimeout });
function harness() {
  let disk = [], failure = false, keyAvailable = true, gate;
  const key = randomBytes(32), writes = [], errors = [];
  const storage = {
    async read() { return structuredClone(disk); },
    async write(records) {
      if (failure) throw Error('disk full');
      disk = structuredClone(records); writes.push(disk);
    }
  };
  const cipher = {
    async seal(id, value) {
      if (gate) { const wait = gate; gate = undefined; await wait; }
      if (!keyAvailable) throw Error('key unavailable');
      assert.ok(Buffer.byteLength(value) < 150000);
      const nonce = randomBytes(12), enc = createCipheriv('aes-256-gcm', key, nonce);
      enc.setAAD(Buffer.from(id));
      const bytes = Buffer.concat([enc.update(value, 'utf8'), enc.final(), enc.getAuthTag()]);
      return { nonce: nonce.toString('base64'), ciphertext: bytes.toString('base64') };
    },
    async open(record) {
      if (!keyAvailable) throw Error('key unavailable');
      const bytes = Buffer.from(record.ciphertext, 'base64');
      const dec = createDecipheriv('aes-256-gcm', key, Buffer.from(record.nonce, 'base64'));
      dec.setAAD(Buffer.from(record.info.id)); dec.setAuthTag(bytes.subarray(-16));
      return Buffer.concat([dec.update(bytes.subarray(0, -16)), dec.final()]).toString('utf8');
    }
  };
  return { create: () => new SettingsDraftStore(storage, cipher, message => errors.push(message)), errors, writes,
    raw: () => JSON.stringify(disk), fail: value => { failure = value; }, key: value => { keyAvailable = value; },
    corrupt: () => { disk[0].ciphertext = 'invalid'; }, delay: promise => { gate = promise; } };
}

test('encrypted drafts restore multiple independent forms and large Unicode documents after restart', async () => {
  const h = harness(), store = h.create(); await store.ready();
  const document = '汉字🦊'.repeat(20000), secret = 'only-in-draft-private-token';
  store.put('mcp/device-a/new', JSON.stringify({ name: 'unfinished', token: secret }));
  store.put('mcp/device-b/existing', JSON.stringify({ revision: 'original', name: 'other' }));
  store.put('instructions/local', document); await store.flush();
  assert.ok(h.writes[0].length > 2);
  for (const text of [secret, 'unfinished', 'mcp/device-a', '汉字']) assert.equal(h.raw().includes(text), false);
  const restarted = h.create(); await restarted.ready();
  assert.equal(restarted.get('instructions/local'), document);
  assert.equal(JSON.parse(restarted.get('mcp/device-a/new')).token, secret);
  assert.equal(JSON.parse(restarted.get('mcp/device-b/existing')).revision, 'original');
  assert.deepEqual(Array.from(restarted.keys('mcp/')), ['mcp/device-a/new', 'mcp/device-b/existing']);
});

test('an in-flight autosave cannot resurrect an explicitly saved or discarded draft', async () => {
  const h = harness(), store = h.create(); await store.ready();
  let release; h.delay(new Promise(resolve => { release = resolve; }));
  store.put('mcp/new', 'old draft'); const first = store.flush(); await new Promise(setImmediate);
  store.remove('mcp/new'); store.put('credentials/new', 'latest secret');
  const second = store.flush(); release(); await Promise.all([first, second]);
  const restarted = h.create(); await restarted.ready();
  assert.equal(restarted.get('mcp/new'), undefined); assert.equal(restarted.get('credentials/new'), 'latest secret');
  store.remove('credentials/new'); await store.flush();
  const cleared = h.create(); await cleared.ready(); assert.equal(cleared.keys('').length, 0);
});

test('failed writes retain input and the last durable file, then a retry writes the newest draft', async () => {
  const h = harness(), store = h.create(); await store.ready();
  store.put('draft', 'first'); await store.flush(); const durable = h.raw();
  h.fail(true); store.put('draft', 'second'); await store.flush();
  assert.equal(store.get('draft'), 'second'); assert.equal(h.raw(), durable); assert.match(h.errors.at(-1), /未能写入/);
  h.fail(false); store.put('draft', 'third'); await store.flush();
  const restarted = h.create(); await restarted.ready(); assert.equal(restarted.get('draft'), 'third'); assert.equal(h.errors.at(-1), '');
});

test('missing encryption keys or corrupt data never replace the original draft file', async () => {
  for (const corrupt of [false, true]) {
    const h = harness(), store = h.create(); await store.ready(); store.put('before', 'original'); await store.flush();
    if (corrupt) h.corrupt(); else h.key(false);
    const original = h.raw(), restarted = h.create(); await restarted.ready();
    restarted.put('after', 'new input'); await restarted.flush();
    assert.equal(restarted.get('after'), 'new input'); assert.equal(h.raw(), original); assert.match(h.errors.at(-1), /原文件已保留/);
    if (!corrupt) {
      h.key(true); await restarted.flush();
      const recovered = h.create(); await recovered.ready();
      assert.equal(recovered.get('before'), 'original'); assert.equal(recovered.get('after'), 'new input');
    }
  }
});
