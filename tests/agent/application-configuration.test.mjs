import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes, createCipheriv, createDecipheriv } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';

const catalog = loadEts('entry/src/main/ets/core/agent/AgentProviderCatalog.ets');
const models = loadEts('entry/src/main/ets/core/agent/AgentAccount.ets', { './AgentProviderCatalog': catalog });
const credentials = loadEts('entry/src/main/ets/core/credentials/Credential.ets');
const providerPolicy = loadEts('entry/src/main/ets/core/agent/AgentProviderPolicy.ets',
  { BuildProfile: { PRODUCT_NAME: 'dev', BUILD_MODE_NAME: 'debug' } });
const { CredentialVault } = loadEts('entry/src/main/ets/core/credentials/CredentialVault.ets', { './Credential': credentials });
const { AgentAccountStore } = loadEts('entry/src/main/ets/core/agent/AgentAccountStore.ets', {
  './AgentAccount': models, './oauth/OAuthCredential': loadEts('entry/src/main/ets/core/agent/oauth/OAuthCredential.ets'),
  './AgentErrorKind': loadEts('entry/src/main/ets/core/agent/AgentErrorKind.ets'), './AgentProviderPolicy': providerPolicy
});
const { ApplicationConfiguration } = loadEts('entry/src/main/ets/core/application/ApplicationConfiguration.ets', {
  '../agent/AgentAccount': models,
  '../settings/AppAppearance': loadEts('entry/src/main/ets/core/settings/AppAppearance.ets'),
  '../settings/TerminalPreferences': loadEts('entry/src/main/ets/core/settings/TerminalPreferences.ets'),
  '../settings/AppZoom': loadEts('entry/src/main/ets/core/settings/AppZoom.ets')
});

function harness() {
  let records = [], accounts = [], nextId = 0, time = 1000, detachFails = false, authenticateCalls = 0, zoomFails = false;
  let appearance = { theme: 'system', accent: 'blue', fontSize: 14 };
  let terminal = { fontId: 'jetbrains-mono', fontSize: 14 }, zoom = 100;
  const hosts = [{ id: 'host-1', credentialId: 'credential-1' }];
  const effects = [], interactions = [], oauth = new Map(), key = randomBytes(32);
  const vault = new CredentialVault({
    async read() { return structuredClone(records); },
    async write(next) { records = structuredClone(next); }
  }, {
    async seal(id, plain) {
      const nonce = randomBytes(12), cipher = createCipheriv('aes-256-gcm', key, nonce);
      cipher.setAAD(Buffer.from(id));
      const bytes = Buffer.concat([cipher.update(plain), cipher.final(), cipher.getAuthTag()]);
      return { nonce: nonce.toString('base64'), ciphertext: bytes.toString('base64') };
    },
    async open(record) {
      const bytes = Buffer.from(record.ciphertext, 'base64'), cipher = createDecipheriv('aes-256-gcm', key, Buffer.from(record.nonce, 'base64'));
      cipher.setAAD(Buffer.from(record.info.id)); cipher.setAuthTag(bytes.subarray(-16));
      return Buffer.concat([cipher.update(bytes.subarray(0, -16)), cipher.final()]).toString();
    }
  }, { async authenticate() { authenticateCalls++; } }, () => time);
  const store = new AgentAccountStore({ async read() { return structuredClone(accounts); }, async write(next) { accounts = structuredClone(next); } },
    vault, () => String(++nextId), () => time);
  store.configureOAuth({ async read(id) { return structuredClone(oauth.get(id)); },
    async write(id, value) { oauth.set(id, structuredClone(value)); }, async remove(id) { oauth.delete(id); } }, async value => value);
  const service = new ApplicationConfiguration({ vault, accounts: store, hosts: () => hosts,
    async detachCredential(id) {
      if (detachFails) throw Error('workbench write failed');
      hosts.forEach(host => { if (host.credentialId === id) host.credentialId = undefined; });
      effects.push('detached');
    },
    newCredentialId: () => 'credential-' + (++nextId),
    keys: {
      async generate() { return { privateKey: 'private-fixture', publicKey: 'ssh-ed25519 public-fixture', algorithm: 'Ed25519', fingerprint: 'SHA256:fixture', encrypted: false }; },
      async inspect() { return { privateKey: 'private-fixture', publicKey: 'ssh-ed25519 public-fixture', algorithm: 'Ed25519', fingerprint: 'SHA256:fixture', encrypted: false }; }
    },
    appearance: () => structuredClone(appearance),
    previewAppearance(value) { effects.push('appearancePreview'); appearance = structuredClone(value); },
    saveAppearance(value) { effects.push('appearanceSave'); appearance = structuredClone(value); },
    commitAppearancePreview() { effects.push('appearanceCommit'); },
    terminal: () => structuredClone(terminal),
    previewTerminal(value) { effects.push('terminalPreview'); terminal = structuredClone(value); },
    saveTerminal(value) { effects.push('terminalSave'); terminal = structuredClone(value); },
    zoom: () => zoom, saveZoom(value) { if (zoomFails) throw Error('Window density failed'); effects.push('zoomSave'); zoom = value; },
    requestInteraction(request) {
      interactions.push(structuredClone(request));
      return { status: 'needsUserInteraction', page: request.kind.startsWith('credential') ? 'credentials' : 'accounts', message: '请在原生页面继续' };
    },
    async verifyAccount() { return 'verified'; },
    async logoutAccount(id, revision) { effects.push('cancelCodexLogin'); await store.remove(id, revision); }
  });
  return { service, vault, store, hosts, effects, interactions, oauth, accounts: () => accounts, records: () => records,
    detachFails: value => { detachFails = value; }, zoomFails: value => { zoomFails = value; }, authCalls: () => authenticateCalls, setTime: value => { time = value; } };
}
const input = (id = 'account-1', baseUrl = 'https://models.example.test/v1') => ({ id, provider: 'deepseek', baseUrl });

test('native credential creation and CodeMode metadata share encrypted storage without returning secrets', async () => {
  const h = harness();
  const info = await h.service.saveCredential('generate', 'Mac mini');
  const listed = JSON.parse(await h.service.execute('list_credentials', {}));
  assert.equal(listed[0].id, info.id);
  assert.equal(listed[0].publicKey, 'ssh-ed25519 public-fixture');
  for (const value of [JSON.stringify(listed), JSON.stringify(info), JSON.stringify(h.records())]) assert.equal(value.includes('private-fixture'), false);
  await h.service.execute('rename_credential', { credentialId: info.id, name: 'Renamed', expectedName: info.name });
  await assert.rejects(h.service.renameCredential(info.id, 'stale', info.name), /已变化/);
  assert.equal((await h.service.listCredentials())[0].name, 'Renamed');
});

test('CodeMode management while locked requests native authentication without attempting a write', async () => {
  const h = harness();
  const reply = JSON.parse(await h.service.execute('generate_ssh_key', { name: 'New key' }));
  assert.equal(reply.status, 'needsUserInteraction');
  assert.equal(h.interactions[0].kind, 'credentialUnlock');
  assert.equal(h.authCalls(), 0);
  assert.equal((await h.service.listCredentials()).length, 0);
});

test('native configuration requests preserve validated public service drafts without forwarding secret fields', async () => {
  const h = harness();
  await h.service.execute('request_configuration', { kind: 'modelAccount', provider: 'azure',
    accountId: 'draft-account', credentialId: 'saved-reference', baseUrl: 'https://fixture.openai.azure.com',
    configJson: '{"azureDeployment":"draft-deployment","azureApiVersion":"2025-04-01-preview"}' });
  assert.equal(h.interactions[0].accountId, 'draft-account'); assert.equal(h.interactions[0].credentialId, 'saved-reference');
  assert.equal(h.interactions[0].config.azureDeployment, 'draft-deployment');
  await assert.rejects(h.service.execute('request_configuration', { kind: 'modelAccount', provider: 'deepseek',
    configJson: '{"apiKey":"must-not-enter"}' }), /公开/);
  assert.equal(h.interactions.length, 1);
  const account = await h.service.saveAccount(input(), 'fixture-key'); h.vault.lock();
  await h.service.execute('configure_model_account', { accountId: account.id, credentialId: 'replacement-reference' });
  assert.equal(h.interactions[1].credentialId, 'replacement-reference'); assert.equal(h.interactions[1].accountId, account.id);
});

test('credential deletion preserves usable secrets if workbench reference persistence fails', async () => {
  const h = harness(); const info = await h.service.saveCredential('password', 'Machine', 'fixture-password');
  h.hosts[0].credentialId = info.id; h.detachFails(true);
  await assert.rejects(h.service.removeCredential(info.id, info.name), /workbench write failed/);
  assert.equal((await h.service.listCredentials()).length, 1);
  assert.equal(h.hosts[0].credentialId, info.id);
  h.detachFails(false); await h.service.execute('remove_credential', { credentialId: info.id, expectedName: info.name });
  assert.equal(h.hosts[0].credentialId, undefined);
  assert.equal((await h.service.listCredentials()).length, 0);
});

test('secret-free account configuration reuses references and rejects rerouting an unchanged key', async () => {
  const h = harness(); const first = await h.service.saveAccount(input(), 'first-fixture-key');
  await assert.rejects(h.service.saveAccount(input('account-2'), 'second-fixture-key'), /已配置/);
  await assert.rejects(h.service.execute('configure_model_account', { accountId: first.id, baseUrl: 'https://other.example.test/v1',
    credentialId: first.credentialId, expectedUpdatedAt: first.updatedAt }), /重新填写 API Key/);
  await assert.rejects(h.service.execute('configure_model_account', { accountId: first.id, configJson: '{"apiKey":"must-not-enter"}' }), /公开/);
  const listed = await h.service.execute('list_model_accounts', {});
  assert.equal(listed.includes('first-fixture-key'), false);
  assert.equal(JSON.parse(listed)[0].credentialId, first.credentialId);
  const reply = JSON.parse(await h.service.execute('configure_model_account', { provider: 'anthropic' }));
  assert.equal(reply.status, 'needsUserInteraction');
  assert.equal(h.interactions[0].kind, 'modelAccount');
  const shared = JSON.parse(await h.service.execute('configure_model_account', { provider: 'anthropic', credentialId: first.credentialId }));
  assert.equal(shared.credentialId, first.credentialId);
  assert.equal(shared.provider, 'anthropic');
  await h.service.removeAccount(first.id, first.updatedAt);
  assert.equal(await h.store.readKey(shared.id), 'first-fixture-key');
});

test('OAuth authorization and logout use shared mutations while preserving native cancellation and secret cleanup', async () => {
  const h = harness();
  const account = await h.store.saveOAuth({ access: 'access-fixture', refresh: 'refresh-fixture', accountId: 'oauth-fixture', expiresAt: 900000 });
  await assert.rejects(h.service.setAccountHosts(account.id, ['missing-host'], account.updatedAt), /不存在/);
  const scoped = JSON.parse(await h.service.execute('set_model_account_hosts', { accountId: account.id, hostIds: ['host-1'], expectedUpdatedAt: account.updatedAt }));
  assert.deepEqual(scoped.oauth.allowedHostIds, ['host-1']);
  await assert.rejects(h.service.setAccountHosts(account.id, [], account.updatedAt), /已变化/);
  await h.service.execute('remove_model_account', { accountId: scoped.id, expectedUpdatedAt: scoped.updatedAt });
  assert.equal(h.oauth.size, 0);
  assert.equal((await h.service.listAccounts()).length, 0);
  assert.deepEqual(h.effects, ['cancelCodexLogin']);
});

test('account revision conflicts prevent stale UI changes and stale validation success', async () => {
  const h = harness(); const first = await h.service.saveAccount(input(), 'first-key');
  await h.service.saveAccount(input(), 'replacement-key', undefined, first.updatedAt);
  await assert.rejects(h.service.removeAccount(first.id, first.updatedAt), /已变化/);
  await assert.rejects(h.service.verifyAccount(first.id, '', async () => {
    await h.service.saveAccount(input(), 'changed-during-verification'); return 'verified';
  }), /验证已作废/);
  assert.equal((await h.service.listAccounts())[0].validation, 'unverified');
});

test('UI and CodeMode settings use the same effects and validate a complete patch before changes', async () => {
  const h = harness();
  const settings = JSON.parse(await h.service.execute('update_settings', { terminalFontId: 'hack', terminalFontSize: 18, zoomPercent: 120 }));
  assert.equal(settings.terminal.fontId, 'hack'); assert.equal(settings.zoomPercent, 120);
  h.effects.length = 0;
  assert.throws(() => h.service.updateSettings({ theme: 'dark', terminalFontId: 'unknown', zoomPercent: 110 }), /无效/);
  assert.deepEqual(h.effects, []);
  h.service.setAppearance({ theme: 'dark', accent: 'green', fontSize: 16 }, true);
  h.service.commitAppearancePreview();
  h.service.setTerminal({ fontId: 'system-mono', fontSize: 16 });
  assert.deepEqual(h.effects, ['appearancePreview', 'appearanceCommit', 'terminalSave']);
  assert.throws(() => h.service.setZoom(123), /步进/);
});

test('failed batch settings report the actual applied values while native settings failures still throw', async () => {
  const h = harness(); h.zoomFails(true);
  const reply = JSON.parse(await h.service.execute('update_settings', { theme: 'dark', terminalFontSize: 18, zoomPercent: 120 }));
  assert.equal(reply.saved, false); assert.equal(reply.error, 'Window density failed');
  assert.equal(reply.settings.appearance.theme, 'dark'); assert.equal(reply.settings.terminal.fontSize, 18);
  assert.equal(reply.settings.zoomPercent, 100);
  assert.throws(() => h.service.updateSettings({ zoomPercent: 130 }), /Window density failed/);
});
