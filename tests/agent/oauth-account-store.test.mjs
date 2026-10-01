import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
import { agentAccountModel as models } from '../helpers/agent-account-model.mjs';
const secrets = loadEts('entry/src/main/ets/core/agent/oauth/OAuthCredential.ets');
const credentials = loadEts('entry/src/main/ets/core/credentials/Credential.ets');
const { CredentialVault } = loadEts('entry/src/main/ets/core/credentials/CredentialVault.ets', { './Credential': credentials });
const { AgentAccountStore } = loadEts('entry/src/main/ets/core/agent/AgentAccountStore.ets', { './AgentAccount': models, './oauth/OAuthCredential': secrets });
const token = (patch = {}) => ({ access: 'secret-access', refresh: 'secret-refresh', expiresAt: 100000, accountId: 'org-fixture', ...patch });
const tick = async () => { for (let i = 0; i < 20; i++) await Promise.resolve(); };
function harness() {
  let accounts = [], next = 0, now = 1000, writesFail = false, refreshCount = 0, refreshing = async value => ({ ...value, access: 'refreshed-access', refresh: 'refreshed-refresh', expiresAt: 900000 });
  const saved = new Map(), events = [];
  const vault = new CredentialVault({ read: async () => [], write: async () => {} }, {}, { authenticate: async () => { throw Error('must not authenticate'); } }, () => now);
  const store = new AgentAccountStore({ read: async () => structuredClone(accounts), write: async values => {
    if (writesFail) throw Error('injected metadata failure'); accounts = structuredClone(values);
  } }, vault, () => String(++next), () => now);
  store.configureOAuth({ read: async id => { if (!saved.has(id)) throw Error('missing'); return structuredClone(saved.get(id)); },
    write: async (id, value) => { assert.equal(saved.has(id), false); saved.set(id, structuredClone(value)); }, remove: async id => { saved.delete(id); }
  }, async value => { refreshCount++; return refreshing(value); });
  store.subscribe(() => events.push('changed'));
  return { store, vault, saved, events, accounts: () => accounts, refreshCount: () => refreshCount,
    setTime: value => { now = value; }, failWrites: value => { writesFail = value; }, refresh: fn => { refreshing = fn; } };
}

test('OAuth saves no token in public metadata and defaults to phone only without unlocking key management', async () => {
  const h = harness(), account = await h.store.saveOAuth(token());
  assert.equal(account.authType, 'oauth'); assert.deepEqual(Array.from(account.oauth.allowedHostIds), []);
  assert.equal(JSON.stringify(h.accounts()).includes('secret-'), false); assert.equal(h.vault.isUnlocked(), false);
  const local = await h.store.credentialForConnection(account.id);
  assert.equal(local.apiKey, 'secret-access'); assert.equal(local.accountId, 'org-fixture'); assert.equal('refresh' in local, false);
  await assert.rejects(h.store.credentialForConnection(account.id, 'server-1'), /尚未获得/);
  await assert.rejects(h.store.readKeyForConnection(account.id), /登录授权/);
  await assert.rejects(h.store.save({ id: account.id, provider: 'openai-codex', baseUrl: account.baseUrl }, 'key'), /API Key/);
  local.apiKey = ''; assert.equal((await h.store.credentialForConnection(account.id)).apiKey, 'secret-access');
});

test('explicit selected hosts gate access and relogin resets remote grants', async () => {
  const h = harness(), account = await h.store.saveOAuth(token());
  await h.store.setAllowedHosts(account.id, ['server-1', 'server-1']);
  assert.equal((await h.store.credentialForConnection(account.id, 'server-1')).apiKey, 'secret-access');
  await assert.rejects(h.store.credentialForConnection(account.id, 'server-2'), /尚未获得/);
  const replacement = await h.store.saveOAuth(token({ access: 'other-access' }));
  assert.equal(replacement.id, account.id); assert.deepEqual(Array.from(replacement.oauth.allowedHostIds), []); assert.equal(h.saved.size, 1);
  await assert.rejects(h.store.credentialForConnection(account.id, 'server-1'), /尚未获得/);
});

test('concurrent requests share a refresh, persist rotation before use, and retain configuration updatedAt', async () => {
  const h = harness(), account = await h.store.saveOAuth(token({ expiresAt: 5000 }));
  const values = await Promise.all(Array.from({ length: 8 }, () => h.store.credentialForConnection(account.id)));
  assert.equal(h.refreshCount(), 1); assert.equal(h.saved.size, 1);
  assert.equal(h.accounts()[0].updatedAt, account.updatedAt); assert.notEqual(h.accounts()[0].credentialId, account.credentialId);
  assert.equal(values.every(value => value.apiKey === 'refreshed-access'), true);
  values[0].apiKey = ''; assert.equal(values[1].apiKey, 'refreshed-access');
});

test('logout wins a late refresh and cannot recreate either account metadata or encrypted record', async () => {
  const h = harness(), account = await h.store.saveOAuth(token({ expiresAt: 5000 }));
  let release; h.refresh(value => new Promise(resolve => { release = () => resolve({ ...value, access: 'late-access', expiresAt: 999999 }); }));
  const request = h.store.credentialForConnection(account.id); await tick();
  await h.store.remove(account.id); release(); await assert.rejects(request, /状态已变化|退出/);
  assert.equal(h.accounts().length, 0); assert.equal(h.saved.size, 0);
});

test('refresh CAS rejects a newer login but preserves a concurrent scope update and rechecks authorization', async () => {
  const h = harness(), account = await h.store.saveOAuth(token({ expiresAt: 5000 }));
  await h.store.setAllowedHosts(account.id, ['server-1']);
  let release; h.refresh(value => new Promise(resolve => { release = () => resolve({ ...value, access: 'late-access', expiresAt: 999999 }); }));
  const request = h.store.credentialForConnection(account.id, 'server-1'); await tick();
  await h.store.setAllowedHosts(account.id, []); release(); await assert.rejects(request, /尚未获得/);
  assert.deepEqual(h.accounts()[0].oauth.allowedHostIds, []); assert.equal(h.saved.size, 1);
  h.setTime(999998);
  const next = h.store.credentialForConnection(account.id); await tick();
  await h.store.saveOAuth(token({ access: 'new-login', expiresAt: 2000000 })); release();
  await assert.rejects(next, /状态已变化/);
  assert.equal((await h.store.credentialForConnection(account.id)).apiKey, 'new-login');
});

test('failed metadata persistence keeps old reference and secret, and failed refresh never leaks rotated access', async () => {
  const h = harness(), account = await h.store.saveOAuth(token({ expiresAt: 5000 }));
  h.failWrites(true); await assert.rejects(h.store.credentialForConnection(account.id), /保存失败/);
  assert.equal(h.accounts()[0].credentialId, account.credentialId); assert.equal(h.saved.size, 1);
  assert.equal(h.saved.get(account.credentialId).access, 'secret-access');
  await assert.rejects(h.store.saveOAuth(token({ access: 'failed-login' })), /metadata/);
  assert.equal(h.saved.size, 1); h.failWrites(false);
  assert.equal((await h.store.credentialForConnection(account.id)).apiKey, 'refreshed-access');
});

test('background or lifecycle changes release no OAuth token, and foreground retry works without management unlock', async () => {
  const h = harness(), account = await h.store.saveOAuth(token({ expiresAt: 5000 }));
  h.vault.foreground(false); await assert.rejects(h.store.credentialForConnection(account.id), /返回 App/);
  h.vault.foreground(true);
  let release; h.refresh(value => new Promise(resolve => { release = () => resolve({ ...value, expiresAt: 999999 }); }));
  const pending = h.store.credentialForConnection(account.id); await tick();
  h.vault.foreground(false); h.vault.foreground(true); release();
  await assert.rejects(pending, /取消/); assert.equal((await h.store.credentialForConnection(account.id)).apiKey, 'secret-access');
  assert.equal(h.vault.isUnlocked(), false);
});

test('malformed public OAuth metadata is rejected rather than becoming an API Key account', async () => {
  const h = harness(), account = await h.store.saveOAuth(token());
  for (const fields of [{ authType: undefined }, { oauth: undefined }, { oauth: { ...account.oauth, allowedHostIds: ['local'] } },
    { oauth: { ...account.oauth, accountId: 'header\ninjection' } }, { baseUrl: 'https://other.test' }, { credentialId: 'agent-key-secret' }])
    assert.equal(models.validAgentAccount({ ...account, ...fields }), false);
  assert.equal(models.validAgentAccount({ ...account, provider: 'openai' }), false);
});

test('OpenAI ChatGPT has separate registration, scoped models and refresh state from legacy Codex',async()=>{
 const h=harness(); const codex=await h.store.saveOAuth(token());
 const chatgpt={clientId:'issued_client',hostId:'urn:uuid:11111111-1111-4111-8111-111111111111',idToken:'secret.header.signature',subject:'private-subject',scopes:['chatgpt.tokens.use.direct'],modelIds:['gpt-5.4']};
 const openai=await h.store.saveOAuth(token({accountId:'siwc-fixture',chatgpt}));
 assert.notEqual(openai.id,codex.id);assert.equal(openai.provider,'openai');assert.equal(openai.baseUrl,'https://api.openai.com/v1');
 assert.deepEqual(Array.from(models.agentAccountModels(openai),m=>m.id),['gpt-5.4']);
 for(const secret of ['private-subject','issued_client','secret.header.signature','secret-access'])assert.ok(!JSON.stringify(h.accounts()).includes(secret));
 assert.equal((await h.store.chatGptRegistration()).chatgpt.clientId,'issued_client');
 await assert.rejects(h.store.credentialForConnection(openai.id,'host'),/尚未获得/);
 await h.store.setAllowedHosts(openai.id,['host']);const connection=await h.store.credentialForConnection(openai.id,'host');
 assert.equal(connection.authType,'oauth');assert.equal(connection.chatgpt,undefined);assert.equal(connection.refresh,undefined);
 const beforeRefresh=(await h.store.list()).find(a=>a.id===openai.id);h.setTime(99999);h.refresh(async value=>({...value,expiresAt:999999,chatgpt:{...value.chatgpt,modelIds:['gpt-5.4-mini']}}));
 await h.store.credentialForConnection(openai.id);const refreshed=(await h.store.list()).find(a=>a.id===openai.id);
 assert.deepEqual(Array.from(refreshed.oauth.models),['gpt-5.4-mini']);assert.equal(refreshed.updatedAt,beforeRefresh.updatedAt);
 await h.store.remove(openai.id);assert.equal((await h.store.list()).length,1);assert.equal((await h.store.list())[0].id,codex.id);
});
