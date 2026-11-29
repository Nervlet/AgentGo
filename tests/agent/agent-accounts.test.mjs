import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes, createCipheriv, createDecipheriv } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
import { agentAccountModel as models, agentProviderCatalog } from '../helpers/agent-account-model.mjs';

const credentialModel = loadEts('entry/src/main/ets/core/credentials/Credential.ets');
const providerPolicy = loadEts('entry/src/main/ets/core/agent/AgentProviderPolicy.ets',
  { BuildProfile: { PRODUCT_NAME: 'dev', BUILD_MODE_NAME: 'debug' } });
const { CredentialVault } = loadEts('entry/src/main/ets/core/credentials/CredentialVault.ets', { './Credential': credentialModel });
const { AgentAccountStore } = loadEts('entry/src/main/ets/core/agent/AgentAccountStore.ets', {
  './AgentAccount': models, './oauth/OAuthCredential': loadEts('entry/src/main/ets/core/agent/oauth/OAuthCredential.ets'),
  './AgentErrorKind': loadEts('entry/src/main/ets/core/agent/AgentErrorKind.ets'), './AgentProviderPolicy': providerPolicy
});

const keyProfiles = agentProviderCatalog.agentProviderProfiles().filter(profile => profile.authType !== 'oauth');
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
const input = (id = 'account-1', patch = {}) => ({ id, provider: 'deepseek',
  baseUrl: 'https://models.example.test/v1', ...patch });
function cloudConfig(provider) {
  const config = JSON.parse(JSON.stringify(models.defaultAgentProviderConfig(provider)));
  if (provider.startsWith('cloudflare-')) config.cloudflareAccountId = '0123456789abcdef0123456789abcdef';
  if (provider === 'cloudflare-ai-gateway') config.cloudflareGatewayId = 'fixture-gateway';
  return config;
}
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
  h.setAccounts([{ ...account, provider: 'openai-codex' }]);
  await assert.rejects(h.store.readKeyForConnection(account.id), /不支持的供应商/);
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
  for (const fields of [{ provider: 'unknown' },
    { baseUrl: 'https://user:pass@example.test' }, { baseUrl: 'https://example.test?key=fixture' },
    { baseUrl: 'https://example.test/#fragment' }, { baseUrl: 'http://example.test/v1' },
    { baseUrl: 'https://example.test:70000/v1' }, { id: '../account' }]) {
    await assert.rejects(h.store.save(input('account-1', fields), 'fixture'));
  }
  assert.equal(h.credentials().length, 0);
  assert.equal(models.normalizeAgentBaseUrl(' http://127.0.0.1:11434/v1/ '), 'http://127.0.0.1:11434/v1');
  assert.equal(models.normalizeAgentBaseUrl('http://[::1]:11434/v1'), 'http://[::1]:11434/v1');
});

test('save does not report verified; key/endpoint changes reset validation and stale verification cannot bless a replacement', async () => {
  const h = harness();
  const original = await h.store.save(input(), 'first-key');
  await h.store.setValidation(original.id, original.updatedAt, 'verified');
  assert.equal((await h.store.list())[0].validation, 'verified');
  const unchanged = await h.store.save(input('account-1'), '');
  assert.equal(unchanged.validation, 'verified');
  const replaced = await h.store.save(input('account-1'), 'replacement-key');
  assert.equal(replaced.validation, 'unverified');
  assert.notEqual(original.credentialId, replaced.credentialId);
  await h.store.setValidation(original.id, original.updatedAt, 'verified');
  assert.equal((await h.store.list())[0].validation, 'unverified');
  await h.store.setValidation(replaced.id, replaced.updatedAt, 'verified');
  const endpointChanged = await h.store.save(input('account-1', { baseUrl: 'https://other.example.test/v1' }), 'endpoint-key');
  assert.equal(endpointChanged.validation, 'unverified');
  assert.equal(endpointChanged.validatedAt, 0);
  assert.equal(h.credentials().length, 1);
});

test('provider identity is fixed and changing an endpoint requires a replacement key', async () => {
  const h = harness();
  await h.store.save(input(), 'first-key');
  await assert.rejects(h.store.save(input('account-1', { baseUrl: 'https://other.example.test/v1' }), ''), /重新填写/);
  await assert.rejects(h.store.save(input('account-1', { provider: 'moonshotai-cn' }), ''), /供应商不能更换/);
  assert.equal(await h.store.readKey('account-1', false), 'first-key');
});

test('failed metadata replacement preserves the previous account and key, and removes staged keys', async () => {
  const h = harness();
  const original = await h.store.save(input(), 'first-key');
  h.metadataFails(true);
  await assert.rejects(h.store.save(input('account-1'), 'replacement-key'), /metadata/);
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
  await Promise.all(Array.from({ length: 8 }, (_, index) => h.store.save(input('account-' + index, { provider: keyProfiles[index].id }), 'key-' + index)));
  assert.equal(h.accounts().length, 8);
  assert.equal(h.credentials().length, 8);
  await Promise.all([h.store.remove('account-0'), h.store.remove('account-1'), h.store.save(input('account-8', { provider: keyProfiles[8].id }), 'key-8')]);
  assert.equal(h.accounts().length, 7);
  assert.equal(h.credentials().length, 7);
  assert.equal(await h.store.readKey('account-8', false), 'key-8');
});

test('delete preserves shared and unrelated credentials and retries its own orphan cleanup', async () => {
  const h = harness();
  const first = await h.store.save(input(), 'shared-key');
  h.setAccounts([first, { ...first, id: 'account-2', provider: 'moonshotai-cn' }]);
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
  const blank = input('new-account', { provider: models.DEFAULT_AGENT_PROVIDER,
    baseUrl: models.defaultAgentBaseUrl(models.DEFAULT_AGENT_PROVIDER), model: models.defaultAgentModel(models.DEFAULT_AGENT_PROVIDER) });
  assert.equal(models.agentAccountDirty(blank, undefined, false), false);
  assert.equal(models.agentAccountDirty({ ...blank, baseUrl: 'https://different.example.test' }, undefined, false), true);
  assert.equal(models.agentAccountDirty(blank, undefined, true), true);
  const saved = { ...input(), credentialId: 'credential-1' };
  assert.equal(models.agentAccountDirty(input(), saved, false), false);
  assert.equal(models.agentAccountDirty(input('account-1', { baseUrl: 'https://other.test/v1' }), saved, false), true);
});

test('removed and unknown providers reject the whole account file without changing metadata or any keys', async () => {
  for (const provider of ['openai-compatible', 'legacy-provider', 'unknown']) {
    const h = harness();
    const saved = await h.store.save(input(), 'fixture-key');
    const current = await h.store.save(input('account-2', { provider: 'moonshotai-cn' }), 'another-fixture-key');
    const invalid = { ...saved, provider };
    h.setAccounts([invalid, current]);
    const originalAccounts = structuredClone(h.accounts()), originalKeys = structuredClone(h.credentials());
    assert.equal(models.validAgentProvider(provider), false);
    assert.equal(models.validAgentAccount(invalid), false);
    await assert.rejects(h.store.list(), /不支持的供应商.*原文件已保留/);
    await assert.rejects(h.store.save(input('account-1', { provider }), 'new-key'));
    await assert.rejects(h.store.readKey(saved.id), /不支持的供应商/);
    await assert.rejects(h.store.readKeyForConnection(current.id), /不支持的供应商/);
    await assert.rejects(h.store.cleanupOrphans(), /不支持的供应商/);
    await assert.rejects(h.store.save(input(), 'replacement-key'), /不支持的供应商/);
    await assert.rejects(h.store.save(input('account-3'), 'new-account-key'), /不支持的供应商/);
    await assert.rejects(h.store.remove(saved.id), /不支持的供应商/);
    await assert.rejects(h.store.setValidation(current.id, current.updatedAt, 'verified'), /不支持的供应商/);
    assert.deepEqual(h.accounts(), originalAccounts);
    assert.deepEqual(h.credentials(), originalKeys);
    assert.equal((await h.vault.read(saved.credentialId, 'apiKey', false)).secret, 'fixture-key');
  }
});

test('every current provider saves and reads its metadata and key through the same validator', async () => {
  const h = harness();
  for (const profile of keyProfiles) {
    const saved = await h.store.save(input('account-' + profile.id, {
      provider: profile.id, baseUrl: profile.baseUrlRequired ? 'https://fixture.openai.azure.com' : profile.baseUrl,
      config: cloudConfig(profile.id), model: profile.defaultModel
    }), 'fixture-' + profile.id);
    assert.equal(models.validAgentAccount(saved), true);
    assert.equal(saved.provider, profile.id);
    assert.equal(await h.store.readKeyForConnection(saved.id), 'fixture-' + profile.id);
  }
  assert.equal((await h.store.list()).length, keyProfiles.length);
});


test('provider configurations need no name and keep existing IDs and credential references when old names disappear', async () => {
  const h = harness();
  const original = await h.store.save(input(), 'fixture-key');
  h.setAccounts([{ ...original, name: 'Old custom account name' }]);
  const listed = (await h.store.list())[0];
  assert.equal('name' in listed, false);
  assert.equal(listed.id, original.id);
  assert.equal(listed.credentialId, original.credentialId);
  const saved = await h.store.save(input(), '');
  assert.equal(saved.id, original.id);
  assert.equal(saved.credentialId, original.credentialId);
  assert.equal('name' in h.accounts()[0], false);
  assert.equal(await h.store.readKeyForConnection(saved.id), 'fixture-key');
});

test('concurrent first-time saves cannot create two configurations for one provider', async () => {
  const h = harness();
  const results = await Promise.allSettled([h.store.save(input('first'), 'key-one'), h.store.save(input('second'), 'key-two')]);
  assert.equal(results.filter(result => result.status === 'fulfilled').length, 1);
  assert.equal(h.accounts().length, 1); assert.equal(h.credentials().length, 1);
  assert.equal(await h.store.readKeyForConnection('first'), 'key-one');
  await assert.rejects(h.store.save(input('second'), 'replacement'), /该供应商已配置/);
});

test('every untouched provider form is clean and clearing one provider leaves others intact', async () => {
  const h = harness();
  for (const profile of keyProfiles) {
    const draft = input('provider-' + profile.id, { provider: profile.id, baseUrl: profile.baseUrl, model: profile.defaultModel,
      config: models.defaultAgentProviderConfig(profile.id) });
    assert.equal(models.agentAccountDirty(draft, undefined, false), false, profile.id);
  }
  await h.store.save(input('first'), 'first-key');
  await h.store.save(input('second', { provider: 'moonshotai-cn' }), 'second-key');
  await h.store.remove('first');
  assert.equal((await h.store.list()).length, 1);
  assert.equal(await h.store.readKeyForConnection('second'), 'second-key');
});

test('provider settings discard obsolete model defaults; only chat selection controls the model', async () => {
  const h = harness();
  const saved = await h.store.save(input(), 'first-key');
  assert.equal(saved.model, undefined);
  assert.equal(models.validAgentAccount(saved), true);
  const legacy = { ...saved, model: 'deepseek-v4-pro' };
  assert.equal(models.copyAgentAccount(legacy).model, undefined);
  assert.equal(models.agentSessionModelId(legacy), models.defaultAgentModel(saved.provider));
  assert.equal(models.agentSessionModelId(legacy, 'deepseek-flash'), 'deepseek-flash');
  assert.equal(models.agentSessionModelId(saved), models.defaultAgentModel(saved.provider));
  const resaved = await h.store.save(input('account-1', { model: 'cannot-set-from-settings' }), '');
  assert.equal(resaved.model, undefined);
  assert.equal(resaved.credentialId, saved.credentialId);
});


test('cloud routing configuration is public and durable while Keys remain only in the encrypted vault', async () => {
  for (const [provider, baseUrl, config] of [
    ['amazon-bedrock', '', { region: 'eu-west-1' }],
    ['azure', 'https://fixture.openai.azure.com', { azureDeployment: 'chat-deployment', azureApiVersion: '2025-04-01-preview' }],
    ['cloudflare-workers-ai', '', { cloudflareAccountId: '0123456789abcdef0123456789abcdef' }],
    ['cloudflare-ai-gateway', '', { cloudflareAccountId: '0123456789abcdef0123456789abcdef', cloudflareGatewayId: 'production' }]
  ]) {
    const h = harness(), key = 'cloud-key-' + provider;
    const draft = input('cloud-account', { provider, baseUrl, config: { ...config, apiKey: 'must-not-enter-public-config' }, apiKey: 'must-not-enter-metadata' });
    const saved = await h.store.save(draft, key);
    assert.deepEqual(JSON.parse(JSON.stringify(saved.config)), config, provider);
    assert.deepEqual(JSON.parse(JSON.stringify((await h.store.list())[0].config)), config);
    assert.equal(await h.store.readKeyForConnection(saved.id), key);
    for (const serialized of [JSON.stringify(h.accounts()), JSON.stringify(h.credentials())]) {
      assert.equal(serialized.includes(key), false); assert.equal(serialized.includes('must-not-enter'), false);
    }
    assert.equal((await h.vault.list(['apiKey'])).length, 1); assert.equal((await h.vault.list()).length, 0);
    const field = Object.keys(config)[0]; saved.config[field] = 'caller-mutation'; draft.config[field] = 'draft-mutation';
    assert.deepEqual(JSON.parse(JSON.stringify((await h.store.list())[0].config)), config, 'metadata must not alias returned or draft config');
  }
});

test('changing a cloud route requires a replacement Key and invalidates old verification atomically', async () => {
  for (const [provider, baseUrl, config, changed] of [
    ['amazon-bedrock', '', { region: 'us-east-1' }, { region: 'eu-west-1' }],
    ['azure', 'https://fixture.openai.azure.com', { azureDeployment: 'original', azureApiVersion: 'v1' }, { azureDeployment: 'replacement', azureApiVersion: 'v1' }],
    ['cloudflare-ai-gateway', '', { cloudflareAccountId: '0123456789abcdef0123456789abcdef', cloudflareGatewayId: 'original' },
      { cloudflareAccountId: 'abcdef0123456789abcdef0123456789', cloudflareGatewayId: 'replacement' }]
  ]) {
    const h = harness(); const originalInput = input('cloud-account', { provider, baseUrl, config });
    const original = await h.store.save(originalInput, 'original-cloud-key');
    await h.store.setValidation(original.id, original.updatedAt, 'verified');
    const nextInput = { ...originalInput, config: changed };
    assert.equal(models.agentCanKeepKey(nextInput, original), false);
    assert.equal(models.agentAccountDirty(nextInput, original, false), true);
    await assert.rejects(h.store.save(nextInput, ''), /重新填写/);
    assert.equal(await h.store.readKeyForConnection(original.id), 'original-cloud-key');
    assert.equal((await h.store.list())[0].validation, 'verified');
    const saved = await h.store.save(nextInput, 'replacement-cloud-key');
    assert.equal(saved.validation, 'unverified'); assert.equal(saved.validatedAt, 0);
    assert.notEqual(saved.credentialId, original.credentialId); assert.equal(h.credentials().length, 1);
    await h.store.setValidation(original.id, original.updatedAt, 'verified');
    assert.equal((await h.store.list())[0].validation, 'unverified');
  }
});

test('invalid and missing cloud routing fields never replace a saved configuration or its Key', async () => {
  const h = harness(); const config = cloudConfig('cloudflare-ai-gateway');
  const original = await h.store.save(input('cloud-account', { provider: 'cloudflare-ai-gateway', baseUrl: '', config }), 'original-key');
  const metadata = JSON.stringify(h.accounts()), keys = JSON.stringify(h.credentials());
  for (const invalid of [undefined, {}, { ...config, cloudflareAccountId: 'not-a-cloudflare-id' },
    { ...config, cloudflareGatewayId: '../gateway' }, { ...config, region: 'us-east-1' }, { ...config, cloudflareAccountId: 123 }]) {
    await assert.rejects(h.store.save(input(original.id, { provider: original.provider, baseUrl: '', config: invalid }), 'replacement'));
    assert.equal(JSON.stringify(h.accounts()), metadata); assert.equal(JSON.stringify(h.credentials()), keys);
  }
});
