import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createCipheriv, createDecipheriv, randomBytes, randomUUID } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';

const models = loadEts('entry/src/main/ets/core/network/NetworkProxyModels.ets', {
  '@kit.ArkTS': { url: { URL: { parseURL: value => new URL(value) } } }
});
const plain = value => JSON.parse(JSON.stringify(value));
const config = (overrides = {}) => ({ enabled: true, subscriptionUrl: 'https://subscription.example/nodes?token=private-subscription-token',
  subscriptionContent: '', mode: 'rule', selectedNode: '', ...overrides });

test('configuration revisions survive encryption and invalid persisted revisions are rejected', async () => {
  const h = harness(); const value = config({ revision: 27 });
  await h.store.save('local', value);
  assert.deepEqual(plain(await h.store.load('local')), value);
  assert.ok(!h.files.get(h.file('local')).toString().includes('"revision"'));
  for (const revision of [-1, 1.1, '27', Number.MAX_SAFE_INTEGER + 1])
    assert.throws(() => models.validateNetworkProxyConfig(config({ revision })), /格式/);
});

function harness() {
  const files = new Map(), directories = new Set(), handles = new Map();
  let nextFd = 0, fail = '', shortWrite = Infinity, gate;
  const key = randomBytes(32), sealedText = [];
  class Cipher {
    async seal(id, text) {
      if (gate) { const wait = gate; gate = undefined; await wait(); }
      sealedText.push(text);
      const nonce = randomBytes(12), cipher = createCipheriv('aes-256-gcm', key, nonce);
      cipher.setAAD(Buffer.from(id));
      return { nonce: nonce.toString('base64'), ciphertext: Buffer.concat([
        cipher.update(Buffer.from(text, 'utf8')), cipher.final(), cipher.getAuthTag()
      ]).toString('base64') };
    }
    async open(record) {
      const data = Buffer.from(record.ciphertext, 'base64');
      const cipher = createDecipheriv('aes-256-gcm', key, Buffer.from(record.nonce, 'base64'));
      cipher.setAAD(Buffer.from(record.info.id)); cipher.setAuthTag(data.subarray(-16));
      return new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat([cipher.update(data.subarray(0, -16)), cipher.final()]));
    }
  }
  function maybeFail(operation) { if (fail === operation) { fail = ''; throw new Error('injected ' + operation + ' failure'); } }
  const fileIo = {
    OpenMode: { CREATE: 1, WRITE_ONLY: 2, TRUNC: 4 },
    accessSync: path => files.has(path) || directories.has(path),
    mkdirSync: path => { directories.add(path); },
    statSync: path => ({ size: files.get(path).length }),
    readTextSync: path => files.get(path).toString('utf8'),
    openSync(path) { maybeFail('open'); const fd = ++nextFd; handles.set(fd, { path, offset: 0 }); files.set(path, Buffer.alloc(0)); return { fd }; },
    writeSync(fd, input) {
      maybeFail('write'); const handle = handles.get(fd); const bytes = Buffer.from(input).subarray(0, shortWrite);
      files.set(handle.path, Buffer.concat([files.get(handle.path), bytes])); handle.offset += bytes.length; return bytes.length;
    },
    fsyncSync() { maybeFail('fsync'); },
    closeSync(file) { handles.delete(file.fd); maybeFail('close'); },
    renameSync(from, to) { maybeFail('rename'); files.set(to, files.get(from)); files.delete(from); },
    unlinkSync(path) { files.delete(path); }
  };
  class Encoder { encodeInto(value) { return Uint8Array.from(Buffer.from(value, 'utf8')); } }
  const { NetworkProxyStore } = loadEts('entry/src/main/ets/core/network/NetworkProxyStore.ets', {
    '@kit.CoreFileKit': { fileIo }, '@kit.ArkTS': { util: { TextEncoder: Encoder, generateRandomUUID: () => randomUUID() } },
    '../credentials/HuksCredentialCipher': { HuksCredentialCipher: Cipher },
    '../credentials/DeviceCredentialStorage': { DeviceCredentialStorage: class {} },
    './NetworkProxyModels': models
  });
  return { store: new NetworkProxyStore({ filesDir: '/private-app' }), files, sealedText, handles,
    file: target => '/private-app/network-proxy/' + target + '.json',
    failNext: operation => { fail = operation; }, shortWrites: bytes => { shortWrite = bytes; },
    gateNextSeal: callback => { gate = callback; } };
}

test('configuration validates actual HTTPS URLs and rejects ambiguous or credential-bearing inputs', () => {
  for (const url of ['https://example.com/sub?token=opaque', 'HTTPS://example.com:443/sub',
    'https://[2001:db8::1]:8443/sub', 'https://例子.测试/sub', '  https://example.com/sub  ']) {
    assert.equal(models.validateNetworkProxyConfig(config({ subscriptionUrl: url })).subscriptionUrl, url.trim());
  }
  for (const url of ['http://example.com', 'https:example.com', 'https:///example.com', 'https://',
    'https://user:password@example.com', 'https://@example.com', 'https://example.com#fragment', 'https://example.com#',
    'https://example.com:70000/sub', 'https://example.com:0/sub', 'https://example.com:abc/sub',
    'https://[not-ipv6]/sub', 'https://%zz.example/sub', 'https://exam ple.com', 'https://example.com\\evil',
    'https://example.com/sub\nsecret', 'https://example.com/\0']) {
    assert.throws(() => models.validateNetworkProxyConfig(config({ subscriptionUrl: url })), /HTTPS/ , url);
  }
  const secret = 'password-that-must-not-appear';
  assert.throws(() => models.validateNetworkProxyConfig(config({ subscriptionUrl: 'https://user:' + secret + '@example.com' })), error => !error.message.includes(secret));
});

test('configuration bounds apply to UTF-8 bytes, node names, targets and malformed Unicode', () => {
  const maximum = models.MAX_NETWORK_PROXY_SUBSCRIPTION_BYTES;
  assert.equal(models.validateNetworkProxyConfig(config({ subscriptionContent: 'x'.repeat(maximum) })).subscriptionContent.length, maximum);
  assert.equal(models.validateNetworkProxyConfig(config({ subscriptionContent: '🌏'.repeat(maximum / 4) })).subscriptionContent.length, maximum / 2);
  for (const content of ['x'.repeat(maximum + 1), '中'.repeat(Math.floor(maximum / 3) + 1), '🌏'.repeat(maximum / 4 + 1), '\uD800', '\uDC00', 'bad\0content']) {
    assert.throws(() => models.validateNetworkProxyConfig(config({ subscriptionContent: content })), /512|格式|Unicode/);
  }
  assert.throws(() => models.validateNetworkProxyConfig(config({ selectedNode: 'n'.repeat(161) })), /格式/);
  assert.throws(() => models.validateNetworkProxyConfig(config({ subscriptionUrl: 'https://example.com/' + 'x'.repeat(4096) })), /格式/);
  assert.throws(() => models.validateNetworkProxyConfig(config({ subscriptionUrl: '', subscriptionContent: '' })), /填写/);
  for (const id of ['../local', 'a/b', 'a\\b', '', 'x'.repeat(101), undefined, null, 123]) {
    assert.throws(() => models.validateNetworkProxyTarget(id), /设备/);
  }
  assert.equal(models.validateNetworkProxyTarget('host_id-123'), 'host_id-123');
  assert.equal(models.validateNetworkProxyConfig(config({ subscriptionContent: 'proxies:\n  - name: cached' })).subscriptionContent, 'proxies:\n  - name: cached');
});

test('store persists only ciphertext and round-trips a surrogate pair on the encryption chunk boundary', async () => {
  const h = harness();
  const prefix = JSON.stringify(config({ subscriptionUrl: '', subscriptionContent: '' }));
  const contentStart = prefix.indexOf('"subscriptionContent":"') + '"subscriptionContent":"'.length;
  const content = 'x'.repeat(15999 - contentStart) + '🌏' + 'y'.repeat(17000) + '中文🔑private-node-password';
  const input = config({ subscriptionUrl: '', subscriptionContent: content });
  assert.equal(JSON.stringify(input).charCodeAt(15999), 0xd83c);
  await h.store.save('local', input);
  assert.deepEqual(plain(await h.store.load('local')), input);
  assert.ok(h.sealedText.length > 2);
  for (const text of h.sealedText) {
    assert.equal(text, Buffer.from(text, 'utf8').toString('utf8'), 'a chunk cannot contain half of a surrogate pair');
    assert.ok(Buffer.byteLength(text) <= 48000);
  }
  const stored = h.files.get(h.file('local')).toString();
  assert.ok(!stored.includes('private-node-password')); assert.ok(!stored.includes('中文')); assert.ok(!stored.includes('subscriptionContent'));
  await h.store.save('server-1', config());
  assert.ok(!h.files.get(h.file('server-1')).toString().includes('private-subscription-token'));
});

test('largest valid Unicode subscription is readable and corrupt or oversized envelopes preserve the original file', async () => {
  const h = harness(), input = config({ subscriptionUrl: '', subscriptionContent: '🌏'.repeat(512 * 1024 / 4) });
  await h.store.save('local', input);
  assert.equal((await h.store.load('local')).subscriptionContent, input.subscriptionContent);
  const file = h.file('local'), original = h.files.get(file);
  const envelope = JSON.parse(original.toString());
  envelope.chunks[0].info.id = 'network-proxy-other-0';
  const foreign = Buffer.from(JSON.stringify(envelope)); h.files.set(file, foreign);
  await assert.rejects(h.store.load('local'), /设备不匹配/); assert.equal(h.files.get(file), foreign);
  for (const broken of ['null', '{', '{"format":1,"chunks":[]}', JSON.stringify({ format: 1, chunks: Array(81).fill({}) })]) {
    const bytes = Buffer.from(broken); h.files.set(file, bytes);
    await assert.rejects(h.store.load('local'), /损坏/); assert.equal(h.files.get(file), bytes);
  }
  const oversized = Buffer.alloc(4 * 1024 * 1024 + 1); h.files.set(file, oversized);
  await assert.rejects(h.store.load('local'), /过大/); assert.equal(h.files.get(file), oversized);
  h.files.set(file, original); assert.deepEqual(plain(await h.store.load('local')), input);
});

test('short writes complete atomically; write, fsync, close and rename failures preserve the old config and clean staging files', async () => {
  const h = harness(), old = config(), next = config({ subscriptionUrl: 'https://example.com/new-secret' });
  h.shortWrites(37); await h.store.save('local', old);
  assert.deepEqual(plain(await h.store.load('local')), old);
  for (const operation of ['open', 'write', 'fsync', 'close', 'rename']) {
    const original = h.files.get(h.file('local')); h.failNext(operation);
    await assert.rejects(h.store.save('local', next), new RegExp(operation));
    assert.equal(h.files.get(h.file('local')), original);
    assert.deepEqual(plain(await h.store.load('local')), old);
    assert.equal([...h.files.keys()].filter(path => path.endsWith('.pending')).length, 0);
    assert.equal(h.handles.size, 0);
  }
  await h.store.save('local', next); assert.deepEqual(plain(await h.store.load('local')), next);
});

test('concurrent saves are ordered, reads await a pending save, and queued config is snapshotted', async () => {
  const h = harness();
  let enter, release; const entered = new Promise(resolve => { enter = resolve; });
  const gate = new Promise(resolve => { release = resolve; });
  h.gateNextSeal(async () => { enter(); await gate; });
  const first = config({ subscriptionUrl: 'https://example.com/first' });
  const second = config({ subscriptionUrl: 'https://example.com/second' });
  const saving = h.store.save('local', first); await entered;
  let readCompleted = false; const reading = h.store.load('local').then(value => { readCompleted = true; return value; });
  await Promise.resolve(); assert.equal(readCompleted, false);
  const queued = h.store.save('local', second); second.subscriptionUrl = 'https://example.com/mutated';
  release(); await saving; await reading; await queued;
  assert.equal((await h.store.load('local')).subscriptionUrl, 'https://example.com/second');
  h.failNext('write'); const failing = h.store.save('local', first); const recovering = h.store.save('local', config());
  await assert.rejects(failing, /write/); await recovering;
  assert.deepEqual(plain(await h.store.load('local')), config());
});
