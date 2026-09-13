import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes, createCipheriv, createDecipheriv } from 'node:crypto';
import { loadEts } from './helpers/ets-loader.mjs';
function harness(existing = false) {
  let queryError;
  let key, generated = 0; const sessions = new Map(); let next = 0;
  const HuksTag = Object.fromEntries(['ALGORITHM', 'KEY_SIZE', 'PURPOSE', 'BLOCK_MODE', 'PADDING', 'NONCE', 'ASSOCIATED_DATA', 'AE_TAG'].map(x => ['HUKS_TAG_' + x, x]));
  const props = options => Object.fromEntries(options.properties.map(p => [p.tag, p.value]));
  const huks = {
    HuksTag, HuksKeyAlg: { HUKS_ALG_AES: 'AES' }, HuksKeySize: { HUKS_AES_KEY_SIZE_256: 256 },
    HuksKeyPurpose: { HUKS_KEY_PURPOSE_ENCRYPT: 1, HUKS_KEY_PURPOSE_DECRYPT: 2 }, HuksCipherMode: { HUKS_MODE_GCM: 'GCM' }, HuksKeyPadding: { HUKS_PADDING_NONE: 0 },
    async isKeyItemExist() {
      if (!key) throw Object.assign(Error('The entity does not exist.'), { code: 12000011 });
      return true;
    },
    async hasKeyItem() { if (queryError) throw queryError; return !!key; },
    async generateKeyItem(alias, options) {
      assert.equal(props(options).KEY_SIZE, 256); assert.equal(key, undefined); generated++; key = randomBytes(32);
    },
    async initSession(alias, options) { if (!key) throw Error('missing device key'); const handle = ++next; sessions.set(handle, props(options)); return { handle }; },
    async finishSession(handle, options) {
      const p = sessions.get(handle); sessions.delete(handle); assert.equal(p.BLOCK_MODE, 'GCM');
      if (p.PURPOSE === 1) {
        const cipher = createCipheriv('aes-256-gcm', key, p.NONCE); cipher.setAAD(p.ASSOCIATED_DATA);
        return { outData: Uint8Array.from(Buffer.concat([cipher.update(options.inData), cipher.final(), cipher.getAuthTag()])) };
      }
      const cipher = createDecipheriv('aes-256-gcm', key, p.NONCE); cipher.setAAD(p.ASSOCIATED_DATA); cipher.setAuthTag(p.AE_TAG);
      return { outData: Uint8Array.from(Buffer.concat([cipher.update(options.inData), cipher.final()])) };
    }, async abortSession(handle) { sessions.delete(handle); }
  };
  class TextEncoder { encodeInto(text) { return Uint8Array.from(Buffer.from(text)); } }
  class TextDecoder { decodeToString(bytes) { return Buffer.from(bytes).toString('utf8'); } }
  class Base64Helper { encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64'); } decodeSync(text) { return Uint8Array.from(Buffer.from(text, 'base64')); } }
  const { HuksCredentialCipher } = loadEts('entry/src/main/ets/service/credentials/HuksCredentialCipher.ets', {
    '@kit.UniversalKeystoreKit': { huks }, '@kit.CryptoArchitectureKit': { cryptoFramework: { createRandom: () => ({ generateRandomSync: n => ({ data: randomBytes(n) }) }) } },
    '@kit.ArkTS': { util: { TextEncoder, TextDecoder, Base64Helper } }
  });
  return { cipher: new HuksCredentialCipher({ async read() { return existing ? [{}] : []; } }), generated: () => generated, failQuery: error => { queryError = error; }, loseKey: () => { key = undefined; } };
}
test('HUKS adapter uses unique nonces, binds credential ids as AAD, handles Unicode and authenticates before returning plaintext', async () => {
  const h = harness(), text = '密钥\n' + 'secret'.repeat(1000);
  const a = await h.cipher.seal('first', text), b = await h.cipher.seal('second', text);
  assert.equal(h.generated(), 1); assert.notEqual(a.nonce, b.nonce); assert.notEqual(a.ciphertext, b.ciphertext);
  assert.equal(await h.cipher.open({ info: { id: 'first' }, ...a }), text);
  await assert.rejects(h.cipher.open({ info: { id: 'other' }, ...a }), /解密失败/);
  const corrupted = Buffer.from(a.ciphertext, 'base64'); corrupted[4] ^= 1;
  await assert.rejects(h.cipher.open({ info: { id: 'first' }, ...a, ciphertext: corrupted.toString('base64') }), /解密失败/);
  h.loseKey(); await assert.rejects(h.cipher.open({ info: { id: 'first' }, ...a })); assert.equal(h.generated(), 1);
});
test('existing ciphertext with a missing device key cannot trigger key replacement', async () => {
  const h = harness(true); await assert.rejects(h.cipher.seal('new', 'secret'), /密钥不可用/); assert.equal(h.generated(), 0);
});

test('keystore query failures must not generate a replacement key, and a later retry remains possible', async () => {
  const h = harness();
  h.failQuery(Object.assign(Error('IPC communication failed'), { code: 12000005 }));
  await assert.rejects(h.cipher.seal('first', 'secret'), /IPC communication failed/);
  assert.equal(h.generated(), 0);
  h.failQuery(undefined);
  const sealed = await h.cipher.seal('first', 'secret');
  assert.equal(h.generated(), 1);
  assert.equal(await h.cipher.open({ info: { id: 'first' }, ...sealed }), 'secret');
});
