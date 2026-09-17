import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
const model = loadEts('entry/src/main/ets/core/agent/oauth/OAuthCredential.ets');
const credential = { access: 'private-access', refresh: 'private-refresh', expiresAt: 100000, accountId: 'private-account' };
function harness() {
  const files = new Map(), directories = new Set(), handles = new Map(); let nextFd = 0, fail = '', shortWrite = Infinity;
  const key = randomBytes(32);
  class Cipher {
    async seal(id, text) { const nonce = randomBytes(12), cipher = createCipheriv('aes-256-gcm', key, nonce);
      cipher.setAAD(Buffer.from(id)); return { nonce: nonce.toString('base64'), ciphertext: Buffer.concat([cipher.update(text), cipher.final(), cipher.getAuthTag()]).toString('base64') }; }
    async open(record) { const bytes = Buffer.from(record.ciphertext, 'base64'), cipher = createDecipheriv('aes-256-gcm', key, Buffer.from(record.nonce, 'base64'));
      cipher.setAAD(Buffer.from(record.info.id)); cipher.setAuthTag(bytes.subarray(-16)); return Buffer.concat([cipher.update(bytes.subarray(0, -16)), cipher.final()]).toString(); }
  }
  const fault = operation => { if (fail === operation) { fail = ''; throw Error('injected secret ' + operation); } };
  const fileIo = { OpenMode: { CREATE: 1, WRITE_ONLY: 2, TRUNC: 4 },
    accessSync: path => files.has(path) || directories.has(path), mkdirSync: path => directories.add(path),
    statSync: path => ({ size: files.get(path).length }), readTextSync: path => files.get(path).toString(),
    openSync: path => { fault('open'); const fd = ++nextFd; files.set(path, Buffer.alloc(0)); handles.set(fd, path); return { fd }; },
    writeSync: (fd, input) => { fault('write'); const bytes = Buffer.from(input).subarray(0, shortWrite), path = handles.get(fd);
      files.set(path, Buffer.concat([files.get(path), bytes])); return bytes.length; },
    fsyncSync: () => fault('fsync'), closeSync: file => { handles.delete(file.fd); fault('close'); },
    renameSync: (from, to) => { fault('rename'); files.set(to, files.get(from)); files.delete(from); }, unlinkSync: path => files.delete(path) };
  const { DeviceOAuthStorage } = loadEts('entry/src/main/ets/core/agent/oauth/DeviceOAuthStorage.ets', {
    '@kit.CoreFileKit': { fileIo }, '@kit.ArkTS': { util: { TextEncoder: class { encodeInto(value) { return Uint8Array.from(Buffer.from(value)); } } } },
    '../../credentials/DeviceCredentialStorage': { DeviceCredentialStorage: class {} },
    '../../credentials/HuksCredentialCipher': { HuksCredentialCipher: Cipher }, './OAuthCredential': model
  });
  return { store: new DeviceOAuthStorage({ filesDir: '/app' }), files, handles, file: id => '/app/agent-oauth/' + id + '.json',
    fail: operation => { fail = operation; }, shortWrite: size => { shortWrite = size; } };
}
test('all OAuth secrets, expiry and account identity are encrypted with record-bound authenticated encryption', async () => {
  const h = harness(); h.shortWrite(7); await h.store.write('agent-oauth-first', credential);
  assert.deepEqual(JSON.parse(JSON.stringify(await h.store.read('agent-oauth-first'))), credential);
  const bytes = h.files.get(h.file('agent-oauth-first'));
  for (const value of Object.values(credential)) assert.equal(bytes.toString().includes(String(value)), false);
  const copied = JSON.parse(bytes.toString()); copied.info.id = 'agent-oauth-other';
  h.files.set(h.file('agent-oauth-other'), Buffer.from(JSON.stringify(copied)));
  await assert.rejects(h.store.read('agent-oauth-other'), /无法读取/);
  await assert.rejects(h.store.write('agent-oauth-first', { ...credential, access: 'replacement' }), /保存失败/);
  assert.equal(h.files.get(h.file('agent-oauth-first')), bytes);
});
test('failed encrypted file writes preserve existing records and remove staging bytes and file handles', async () => {
  const h = harness(); await h.store.write('agent-oauth-first', credential); const original = h.files.get(h.file('agent-oauth-first'));
  for (const operation of ['open', 'write', 'fsync', 'close', 'rename']) {
    h.fail(operation); await assert.rejects(h.store.write('agent-oauth-new', credential), /保存失败/);
    assert.equal(h.files.get(h.file('agent-oauth-first')), original); assert.equal(h.files.has(h.file('agent-oauth-new')), false);
    assert.equal([...h.files.keys()].some(path => path.endsWith('.pending')), false); assert.equal(h.handles.size, 0);
  }
  for (const id of ['../escape', 'agent-key-other', 'agent-oauth-../escape']) await assert.rejects(h.store.read(id), /引用无效/);
  await h.store.remove('agent-oauth-first'); assert.equal(h.files.has(h.file('agent-oauth-first')), false);
});
