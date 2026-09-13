import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes, createCipheriv, createDecipheriv } from 'node:crypto';
import { loadEts } from './helpers/ets-loader.mjs';
import { agentAccountModel as models } from './helpers/agent-account-model.mjs';

const { CredentialVault } = loadEts('entry/src/main/ets/service/credentials/CredentialVault.ets');
const { AgentAccountStore } = loadEts('entry/src/main/ets/service/agent/AgentAccountStore.ets', {
  '../../model/AgentAccount': models
});

function harness() {
  let accounts = [], credentials = [], nextId = 0, time = 1000, metadataFails = false, vaultFails = false;
  let authenticate = async () => {};
  const key = randomBytes(32);
  const vault = new CredentialVault({
    async read() { return structuredClone(credentials); },
    async write(value) { if (vaultFails) throw Error('vault write failed'); credentials = structuredClone(value); }
  }, {
    async seal(id, value) {
      const nonce = randomBytes(12), cipher = createCipheriv('aes-256-gcm', key, nonce);
      cipher.setAAD(Buffer.from(id));
      const data = Buffer.concat([cipher.update(value), cipher.final(), cipher.getAuthTag()]);
      return { nonce: nonce.toString('base64'), ciphertext: data.toString('base64') };
    },
    async open(record) {
      const data = Buffer.from(record.ciphertext, 'base64');
      const cipher = createDecipheriv('aes-256-gcm', key, Buffer.from(record.nonce, 'base64'));
      cipher.setAAD(Buffer.from(record.info.id)); cipher.setAuthTag(data.subarray(-16));
      return Buffer.concat([cipher.update(data.subarray(0, -16)), cipher.final()]).toString();
    }
  }, { authenticate() { return authenticate(); } }, () => time);
  const storage = {
    async read() { return structuredClone(accounts); },
    async write(value) { if (metadataFails) throw Error('metadata write failed'); accounts = structuredClone(value); }
  };
  const store = new AgentAccountStore(storage, vault, () => String(++nextId), () => time);
  return {
    store, vault, accounts: () => accounts, credentials: () => credentials,
    metadataFails: value => { metadataFails = value; }, vaultFails: value => { vaultFails = value; },
    setAccounts: value => { accounts = structuredClone(value); }, setTime: value => { time = value; },
    authenticate: fn => { authenticate = fn; }
  };
}
const input = (id = 'account-1', patch = {}) => ({ id, name: 'Development', provider: 'deepseek',
  baseUrl: 'https://models.example.test/v1', model: 'test-model', ...patch });
const credentialInfo = (id, kind = 'password') => ({ id, name: 'SSH credential', kind,
  algorithm: '', publicKey: '', fingerprint: '', encryptedKey: false, createdAt: 1000 });

test('Chat reads a configured model Key without management authentication, including after backgrounding', async () => {
  const h = harness(); const account = await h.store.save(input(), 'chat-fixture-key');
  h.vault.lock(); h.authenticate(async () => { throw Error('management authentication required'); });
  assert.equal(await h.store.readKeyForConnection(account.id), 'chat-fixture-key');
  h.vault.foreground(false); h.setTime(900000); h.vault.foreground(true);
  assert.equal(await h.store.readKeyForConnection(account.id), 'chat-fixture-key');
  assert.equal(h.vault.isUnlocked(), false);
  await assert.rejects(h.store.readKey(account.id, false), /锁定/);
  await assert.rejects(h.store.save(input(), 'replacement'), /authentication required/);
  await assert.rejects(h.store.remove(account.id), /authentication required/);
  h.setAccounts([{ ...account, provider: 'openai' }]);
  await assert.rejects(h.store.readKeyForConnection(account.id), /暂不支持/);
  h.setAccounts([]); await assert.rejects(h.store.readKeyForConnection(account.id), /删除/);
});

test('metadata remains public, API keys use the authenticated encrypted vault, and SSH callers only see SSH kinds', async () => {
  const h = harness();
  await h.vault.save(credentialInfo('ssh-1'), { kind: 'password', secret: 'ssh-fixture', passphrase: '' });
  const account = await h.store.save({ ...input(), secret: 'must-not-persist' }, 'api-fixture-key');
  assert.equal(account.validation, 'unverified');
  assert.equal(account.validatedAt, 0);
  assert.equal(await h.store.readKey(account.id, false), 'api-fixture-key');
  assert.equal(JSON.stringify(h.accounts()).includes('api-fixture-key'), false);
  assert.equal(JSON.stringify(h.accounts()).includes('must-not-persist'), false);
  assert.equal(JSON.stringify(h.credentials()).includes('api-fixture-key'), false);
  assert.equal((await h.vault.list()).length, 1);
  assert.equal((await h.vault.list(['apiKey'])).length, 1);
  h.vault.lock();
  await assert.rejects(h.store.readKey(account.id, false), /锁定/);
  assert.equal(await h.store.readKey(account.id, true), 'api-fixture-key');
});

test('missing and malformed account fields or unsafe endpoints fail before a key is saved', async () => {
  const h = harness();
  await assert.rejects(h.store.save(input(), ''), /API Key/);
  for (const fields of [{ name: ' ' }, { model: '' }, { model: 'foo\nbar' }, { provider: 'unknown' },
    { baseUrl: 'https://user:pass@example.test' }, { baseUrl: 'https://example.test?key=fixture' },
    { baseUrl: 'https://example.test/#fragment' }, { baseUrl: 'http://example.test/v1' },
    { baseUrl: 'https://example.test:70000/v1' }, { id: '../account' }]) {
    await assert.rejects(h.store.save(input('account-1', fields), 'fixture'));
  }
  assert.equal(h.credentials().length, 0);
  assert.equal(models.normalizeAgentBaseUrl(' http://127.0.0.1:11434/v1/ '), 'http://127.0.0.1:11434/v1');
  assert.equal(models.normalizeAgentBaseUrl('http://[::1]:11434/v1'), 'http://[::1]:11434/v1');
});

test('save does not report verified; key/model changes reset validation and stale verification cannot bless a replacement', async () => {
  const h = harness();
  const original = await h.store.save(input(), 'first-key');
  await h.store.setValidation(original.id, original.updatedAt, 'verified');
  assert.equal((await h.store.list())[0].validation, 'verified');
  const renamed = await h.store.save(input('account-1', { name: 'Renamed' }), '');
  assert.equal(renamed.validation, 'verified');
  const replaced = await h.store.save(input('account-1'), 'replacement-key');
  assert.equal(replaced.validation, 'unverified');
  assert.notEqual(original.credentialId, replaced.credentialId);
  await h.store.setValidation(original.id, original.updatedAt, 'verified');
  assert.equal((await h.store.list())[0].validation, 'unverified');
  await h.store.setValidation(replaced.id, replaced.updatedAt, 'verified');
  const modelChanged = await h.store.save(input('account-1', { model: 'another-model' }), '');
  assert.equal(modelChanged.validation, 'unverified');
  assert.equal(modelChanged.validatedAt, 0);
  assert.equal(h.credentials().length, 1);
});

test('changing providers or endpoints requires explicitly supplying a replacement key', async () => {
  const h = harness();
  await h.store.save(input(), 'first-key');
  await assert.rejects(h.store.save(input('account-1', { baseUrl: 'https://other.example.test/v1' }), ''), /重新填写/);
  await assert.rejects(h.store.save(input('account-1', { provider: 'moonshotai-cn' }), ''), /重新填写/);
  assert.equal(await h.store.readKey('account-1', false), 'first-key');
});

test('failed metadata replacement preserves the previous account and key, and removes staged keys', async () => {
  const h = harness();
  const original = await h.store.save(input(), 'first-key');
  h.metadataFails(true);
  await assert.rejects(h.store.save(input('account-1', { model: 'new-model' }), 'replacement-key'), /metadata/);
  assert.equal(h.accounts()[0].credentialId, original.credentialId);
  assert.equal(h.credentials().length, 1);
  assert.equal(await h.store.readKey(original.id, false), 'first-key');
  h.metadataFails(false);
  await h.store.save(input('account-1', { model: 'new-model' }), 'replacement-key');
  assert.equal(h.credentials().length, 1);
  assert.equal(await h.store.readKey(original.id, false), 'replacement-key');
});

test('concurrent account saves and deletes are serialized without lost records', async () => {
  const h = harness();
  await Promise.all(Array.from({ length: 8 }, (_, index) => h.store.save(input('account-' + index), 'key-' + index)));
  assert.equal(h.accounts().length, 8);
  assert.equal(h.credentials().length, 8);
  await Promise.all([h.store.remove('account-0'), h.store.remove('account-1'), h.store.save(input('account-8'), 'key-8')]);
  assert.equal(h.accounts().length, 7);
  assert.equal(h.credentials().length, 7);
  assert.equal(await h.store.readKey('account-8', false), 'key-8');
});

test('delete preserves shared and unrelated credentials and retries its own orphan cleanup', async () => {
  const h = harness();
  const first = await h.store.save(input(), 'shared-key');
  h.setAccounts([first, { ...first, id: 'account-2', name: 'Shared account' }]);
  await h.vault.save(credentialInfo('ssh-1'), { kind: 'password', secret: 'ssh-fixture', passphrase: '' });
  await h.vault.save(credentialInfo('plugin-1', 'pluginToken'), { kind: 'pluginToken', secret: 'plugin-fixture', passphrase: '' });
  await h.store.remove(first.id);
  assert.equal(await h.store.readKey('account-2', false), 'shared-key');
  h.vaultFails(true);
  await h.store.remove('account-2');
  assert.equal(h.accounts().length, 0);
  assert.equal(h.credentials().length, 3);
  h.vaultFails(false);
  await h.store.cleanupOrphans();
  assert.deepEqual(h.credentials().map(item => item.info.id).sort(), ['plugin-1', 'ssh-1']);
});

test('corrupt metadata never triggers cleanup or overwrites intact keys', async () => {
  const h = harness();
  const saved = await h.store.save(input(), 'first-key');
  h.setAccounts([{ ...saved, credentialId: '', validation: 'verified' }]);
  await assert.rejects(h.store.list(), /损坏/);
  await assert.rejects(h.store.cleanupOrphans(), /损坏/);
  await assert.rejects(h.store.save(input(), 'replacement-key'), /损坏/);
  assert.equal(h.credentials().length, 1);
  h.setAccounts([saved, saved]);
  await assert.rejects(h.store.list(), /损坏/);
});

test('cancelled device authentication saves no metadata or key, and missing saved keys fail explicitly', async () => {
  const h = harness();
  h.authenticate(async () => { throw Error('authentication cancelled'); });
  await assert.rejects(h.store.save(input(), 'fixture-key'), /cancelled/);
  assert.equal(h.accounts().length, 0);
  assert.equal(h.credentials().length, 0);
  h.authenticate(async () => {});
  const saved = await h.store.save(input(), 'fixture-key');
  await h.vault.remove(saved.credentialId);
  await assert.rejects(h.store.save(input(), ''), /删除/);
  await assert.rejects(h.store.readKey(saved.id), /删除/);
});

test('account dirty detection survives layout changes and ignores unedited default new forms', () => {
  const blank = input('new-account', { name: '', provider: models.DEFAULT_AGENT_PROVIDER,
    baseUrl: models.defaultAgentBaseUrl(models.DEFAULT_AGENT_PROVIDER), model: models.defaultAgentModel(models.DEFAULT_AGENT_PROVIDER) });
  assert.equal(models.agentAccountDirty(blank, undefined, false), false);
  assert.equal(models.agentAccountDirty({ ...blank, model: 'chosen-model' }, undefined, false), true);
  assert.equal(models.agentAccountDirty(blank, undefined, true), true);
  const saved = { ...input(), credentialId: 'credential-1' };
  assert.equal(models.agentAccountDirty(input(), saved, false), false);
  assert.equal(models.agentAccountDirty(input('account-1', { baseUrl: 'https://other.test/v1' }), saved, false), true);
});

test('removed providers remain readable and deletable without becoming runnable or losing encrypted keys', async () => {
  for (const provider of ['anthropic', 'openai', 'openai-compatible']) {
    const h = harness();
    const saved = await h.store.save(input(), 'legacy-fixture-key');
    const legacy = { ...saved, provider };
    h.setAccounts([legacy]);
    assert.equal((await h.store.list())[0].provider, provider);
    assert.match(models.agentValidationLabel(legacy), /暂不支持/);
    await assert.rejects(h.store.save(input('account-1', { provider }), 'new-key'));
    await assert.rejects(h.store.readKey(saved.id), /暂不支持/);
    await h.store.cleanupOrphans();
    assert.equal(h.credentials().length, 1);
    await assert.rejects(h.store.save(input(), ''), /重新填写/);
    assert.equal(h.accounts()[0].provider, provider);
    await h.store.remove(saved.id);
    assert.equal(h.accounts().length, 0);
    assert.equal(h.credentials().length, 0);
  }
});

test('converting a legacy account to a domestic provider requires a new key and resets validation', async () => {
  const h = harness(); const saved = await h.store.save(input(), 'legacy-fixture-key');
  h.setAccounts([{ ...saved, provider: 'anthropic', validation: 'verified', validatedAt: 1000 }]);
  const converted = await h.store.save(input(), 'domestic-fixture-key');
  assert.equal(converted.provider, 'deepseek');
  assert.equal(converted.validation, 'unverified');
  assert.notEqual(converted.credentialId, saved.credentialId);
  assert.equal(await h.store.readKey(converted.id), 'domestic-fixture-key');
  assert.equal(h.credentials().length, 1);
});
