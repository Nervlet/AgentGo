import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes, createCipheriv, createDecipheriv } from 'node:crypto';
import { loadEts } from './helpers/ets-loader.mjs';
const { CredentialVault } = loadEts('entry/src/main/ets/service/credentials/CredentialVault.ets');
function harness() {
  let records = [], time = 1000, authCalls = 0, failWrite = false, approve = async () => {};
  const key = randomBytes(32);
  const storage = { async read() { return structuredClone(records); }, async write(value) {
    if (failWrite) throw Error('disk full'); records = structuredClone(value);
  } };
  const cipher = {
    async seal(id, value) {
      const nonce = randomBytes(12), cipher = createCipheriv('aes-256-gcm', key, nonce); cipher.setAAD(Buffer.from(id));
      const ciphertext = Buffer.concat([cipher.update(value, 'utf8'), cipher.final(), cipher.getAuthTag()]);
      return { nonce: nonce.toString('base64'), ciphertext: ciphertext.toString('base64') };
    },
    async open(record) {
      const bytes = Buffer.from(record.ciphertext, 'base64'), decipher = createDecipheriv('aes-256-gcm', key, Buffer.from(record.nonce, 'base64'));
      decipher.setAAD(Buffer.from(record.info.id)); decipher.setAuthTag(bytes.subarray(-16));
      return Buffer.concat([decipher.update(bytes.subarray(0, -16)), decipher.final()]).toString('utf8');
    }
  };
  const access = { async authenticate() { authCalls++; await approve(); } };
  return { vault: new CredentialVault(storage, cipher, access, () => time), records: () => records,
    time: value => { time = value; }, authCalls: () => authCalls, approve: value => { approve = value; }, failWrite: value => { failWrite = value; } };
}
const info = (id = 'credential-test', kind = 'password') => ({ id, kind, name: 'Test', publicKey: '', fingerprint: '', algorithm: '', encryptedKey: false, createdAt: 1000 });
const value = { kind: 'password', secret: 'sensitive-password', passphrase: '' };
test('only authenticated ciphertext persists; metadata is readable while locked and credentials are not', async () => {
  const h = harness(); await h.vault.save(info(), value);
  assert.equal(h.authCalls(), 1); assert.ok(!JSON.stringify(h.records()).includes(value.secret));
  assert.equal((await h.vault.read(info().id, 'password', false)).secret, value.secret);
  h.vault.lock(); assert.equal((await h.vault.list()).length, 1);
  await assert.rejects(h.vault.read(info().id, 'password', false), /锁定/);
  await assert.rejects(h.vault.read(info().id, 'privateKey', true), /不匹配/);
});
test('concurrent unlocks share one prompt, cancellation stays locked, explicit locking invalidates in-flight approval', async () => {
  const h = harness(); let resolve; h.approve(() => new Promise(r => { resolve = r; }));
  const first = h.vault.unlock(), second = h.vault.unlock(); assert.equal(h.authCalls(), 1);
  h.vault.lock(); resolve(); await assert.rejects(first, /取消/); await assert.rejects(second, /取消/);
  assert.equal(h.vault.isUnlocked(), false);
  h.approve(async () => { throw Error('cancelled'); }); await assert.rejects(h.vault.unlock());
  assert.equal(h.vault.isUnlocked(), false);
});
test('lease expires in five minutes and background grace cannot revive an expired unlock', async () => {
  const h = harness(); await h.vault.unlock(); h.time(301001); assert.equal(h.vault.isUnlocked(), false);
  await h.vault.unlock(); h.vault.foreground(false); h.time(331002); assert.equal(h.vault.isUnlocked(), false);
  h.vault.foreground(true); assert.equal(h.vault.isUnlocked(), false);
  await h.vault.unlock(); h.vault.foreground(false); h.time(332000); h.vault.foreground(true); assert.equal(h.vault.isUnlocked(), true);
});
test('tampered ciphertext and swapping record ids fail authentication', async () => {
  const h = harness(); await h.vault.save(info(), value);
  h.records()[0].info.id = 'credential-swapped'; await assert.rejects(h.vault.read('credential-swapped', 'password', false));
  h.records()[0].info.id = info().id;
  const b = Buffer.from(h.records()[0].ciphertext, 'base64'); b[0] ^= 1; h.records()[0].ciphertext = b.toString('base64');
  await assert.rejects(h.vault.read(info().id, 'password', false));
});
test('concurrent updates do not lose records; failed writes preserve previous disk data and explicit retry succeeds', async () => {
  const h = harness(); await Promise.all(Array.from({ length: 8 }, (_, i) => h.vault.save(info('credential-' + i), value)));
  assert.equal(h.records().length, 8);
  h.failWrite(true); await assert.rejects(h.vault.rename('credential-0', 'changed'));
  assert.equal(h.records().find(r => r.info.id === 'credential-0').info.name, 'Test'); h.failWrite(false);
  await h.vault.rename('credential-0', 'changed'); assert.equal(h.records().find(r => r.info.id === 'credential-0').info.name, 'changed');
  await h.vault.remove('credential-0'); await assert.rejects(h.vault.read('credential-0', 'password', false), /删除/);
});
