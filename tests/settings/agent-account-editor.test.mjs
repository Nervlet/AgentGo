import { zh } from '../helpers/localization.mjs';
import { memorySettingsDrafts } from '../helpers/settings-drafts-harness.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const catalog = loadEts('entry/src/main/ets/core/agent/AgentProviderCatalog.ets');
const model = loadEts('entry/src/main/ets/core/agent/AgentAccount.ets', { './AgentProviderCatalog': catalog });
const { ApplicationConfiguration } = loadEts('entry/src/main/ets/core/application/ApplicationConfiguration.ets', {
  '../agent/AgentAccount': model,
  '../settings/AppAppearance': loadEts('entry/src/main/ets/core/settings/AppAppearance.ets'),
  '../settings/TerminalPreferences': loadEts('entry/src/main/ets/core/settings/TerminalPreferences.ets'),
  '../settings/AppZoom': loadEts('entry/src/main/ets/core/settings/AppZoom.ets')
});
const codexEditor = loadEts('entry/src/main/ets/features/settings/model/CodexAccountEditor.ets');
const editor = loadEts('entry/src/main/ets/shared/model/EditorStatus.ets');
const source = readFileSync(new URL('../../entry/src/main/ets/features/settings/components/AgentAccountsPage.ets', import.meta.url), 'utf8');
// Run the component's real controller; ArkUI-only builders and state decorators do not execute in Node.
const compiled = compileArkUIController(source, 'AgentAccountsPage');
const plain = value => JSON.parse(JSON.stringify(value));
function account(provider = 'deepseek') {
  return { id: 'saved-' + provider, provider,
    baseUrl: model.defaultAgentBaseUrl(provider) || (provider === 'azure' ? 'https://fixture.openai.azure.com' : ''),
    config: { ...model.defaultAgentProviderConfig(provider), ...(provider.startsWith('cloudflare-') ? { cloudflareAccountId: 'a'.repeat(32), ...(provider === 'cloudflare-ai-gateway' ? { cloudflareGatewayId: 'fixture-gateway' } : {}) } : {}) },
    model: model.defaultAgentModel(provider), credentialId: 'credential-existing',
    validation: 'unverified', validatedAt: 0, createdAt: 1000, updatedAt: 1000 };
}
const policyFor = buildMode => loadEts('entry/src/main/ets/core/agent/AgentProviderPolicy.ets',
  { BuildProfile: { PRODUCT_NAME: 'default', BUILD_MODE_NAME: buildMode } });
function harness(initial = [], policy = policyFor('debug')) {
  let items = structuredClone(initial), nextId = 0, readError = '';
  const calls = { saves: [], verifies: [], validations: [], deletes: [], editor: [], closes: 0, leaveAllowed: [], leaveCancelled: [] };
  const store = {
    async list() { if (readError) throw Error(readError); return structuredClone(items); },
    async save(input, key, credentialId) {
      calls.saves.push({ input: plain(input), key, credentialId });
      const saved = { ...plain(input), credentialId: 'credential-fixture', validation: 'unverified', validatedAt: 0,
        createdAt: 1000, updatedAt: 1001 };
      items = [...items.filter(item => item.id !== saved.id), saved];
      return saved;
    },
    async readKey(id, unlock) { assert.equal(unlock, false); return 'stored-key-' + id; },
    async setValidation(...args) { calls.validations.push(plain(args)); },
    async remove(id) { calls.deletes.push(id); items = items.filter(item => item.id !== id); }
  };
  const drafts = memorySettingsDrafts();
  const dependencies = {
    '../../../core/storage/SettingsDrafts': { SettingsDrafts: drafts },
    '../../../core/application/ApplicationConfiguration': { ApplicationConfiguration: { manager: () => new ApplicationConfiguration({ accounts: store }) } },
    '../model/CodexAccountEditor': codexEditor, '../../../core/agent/AgentAccount': model, '../../../core/agent/AgentProviderCatalog': catalog, '../../../shared/model/EditorStatus': editor,
    '../../../core/agent/AgentProviderPolicy': policy,
    '@kit.IMEKit': { inputMethod: { getController: () => ({ stopInputSession: async () => {} }) } },
    '../../../core/agent/AgentAccountRuntime': { AgentAccountRuntime: { configure() {}, codexLoginStatus: () => ({ status: 'idle', verificationUri: '', userCode: '', expiresAt: 0, message: '', accountId: '' }), subscribe: () => () => {}, subscribeCodexLogin: () => () => {}, store: () => store, newId: () => 'new-' + ++nextId } }
  };
  const result = { exports: {} };
  runEts(compiled, { exports: result.exports, __nativeDependencies: dependencies, Scroller: class { scrollEdge() {} }, Edge: { Top: 'top' }, require(name) {
    assert.ok(name in dependencies, 'Unexpected runtime dependency: ' + name); return dependencies[name];
  } });
  const page = new result.exports.AgentAccountsPage();
  page.items = structuredClone(items); page.loaded = true; page.viewportWidth = 390;
  page.onEditorState = status => calls.editor.push(plain(status));
  page.onClose = () => { calls.closes++; };
  page.onLeaveAllowed = id => calls.leaveAllowed.push(id);
  page.onLeaveCancelled = id => calls.leaveCancelled.push(id);
  page.onVerify = async value => { calls.verifies.push(plain(value)); return 'verified'; };
  return { page, calls, store, drafts, failRead: message => { readError = message; } };
}

test('saved model key preview never backfills the replacement field or becomes an edit draft', async () => {
  const {page,drafts,calls}=harness([account()]);page.open('deepseek');
  assert.equal(await page.readSavedKey(),'stored-key-saved-deepseek');assert.equal(page.apiKey,'');assert.equal(page.editorStatus().dirty,false);
  page.keepDraft();assert.equal(JSON.stringify(drafts.snapshot()).includes('stored-key'),false);assert.equal(calls.saves.length,0);
  page.baseUrl='https://different.test/v1';assert.equal(page.canKeepKey(),false);await page.readSavedKey();assert.equal(page.apiKey,'');
});

test('native model requests open the exact saved account and preserve a public draft plus encrypted credential reference', async () => {
  const saved = account('azure'), { page, calls } = harness([saved]);
  const acknowledgements = [];
  page.onConfigurationApplied = value => acknowledgements.push(value);
  page.configurationRequest = JSON.stringify({ kind: 'modelAccount', accountId: saved.id, provider: saved.provider,
    credentialId: 'replacement-reference', baseUrl: 'https://new.openai.azure.com',
    config: { azureDeployment: 'replacement-deployment', azureApiVersion: '2025-04-01-preview' } });
  page.loaded = false; page.applyConfigurationRequest(); assert.equal(page.page, 'list');
  await page.initialize();
  assert.equal(page.page, 'detail'); assert.equal(page.selectedId, saved.id);
  assert.equal(page.baseUrl, 'https://new.openai.azure.com'); assert.equal(page.config.azureDeployment, 'replacement-deployment');
  assert.equal(page.apiKey, ''); assert.equal(page.requestedCredentialId, 'replacement-reference');
  assert.equal(page.canSave(), true); assert.equal(page.editorStatus().dirty, true);
  page.applyConfigurationRequest(); assert.equal(acknowledgements.length, 1);
  await page.save(); assert.equal(calls.saves[0].credentialId, 'replacement-reference'); assert.equal(calls.saves[0].key, '');
  assert.equal(page.requestedCredentialId, '');
});

test('reviewed builds list no Codex account, row or login page', async () => {
  const release = policyFor('release'), saved = account();
  assert.equal(release.CODEX_SERVICE_AVAILABLE, false);
  const { page } = harness([saved, { ...account(), id: 'saved-codex', provider: 'openai-codex' }], release);
  page.page = 'catalog';
  assert.equal(page.showCodexCard(), false);
  const expected = catalog.agentProviderProfiles().filter(item => release.modelProviderAvailable(item.id));
  assert.deepEqual(Array.from(page.visibleProfiles(), item => item.id).sort(), Array.from(expected, item => item.id).sort());
  for (const blocked of ['meta', 'anthropic', 'amazon-bedrock', 'azure', 'opencode']) {
    page.open(blocked); assert.equal(page.page, 'catalog');
  }
  page.open('opencode-go'); assert.equal(page.page, 'detail'); assert.equal(page.provider, 'opencode-go');
  page.page = 'list'; const provider = page.provider; page.open('openai-codex');
  assert.equal(page.page, 'list'); assert.equal(page.provider, provider);
  await page.initialize();
  assert.deepEqual(page.items.map(item => item.provider), ['deepseek']);
  assert.equal(page.page, 'list');
});

const devPolicy = policyFor('debug');
test('dev builds keep the Codex sign-in entry and its saved account', async () => {
  assert.equal(devPolicy.CODEX_SERVICE_AVAILABLE, true);
  const { page } = harness([{ ...account(), id: 'saved-codex', provider: 'openai-codex' }], devPolicy);
  page.page = 'catalog'; assert.equal(page.showCodexCard(), true);
  page.page = 'list'; page.open('openai-codex'); assert.equal(page.page, 'codex');
  await page.initialize(); assert.deepEqual(page.items.map(item => item.provider), ['openai-codex']);
});

test('native login requests open Codex sign-in, defer until foreground and refuse API-key providers', () => {
  const { page } = harness([]);
  const acknowledgements = []; page.onConfigurationApplied = value => acknowledgements.push(value);
  page.configurationRequest = JSON.stringify({ kind: 'modelLogin', provider: 'openai-codex' });
  page.foreground = false; page.applyConfigurationRequest(); assert.equal(page.page, 'list');
  page.foreground = true; page.applyConfigurationRequest(); assert.equal(page.page, 'codex');
  assert.equal(acknowledgements.length, 1); assert.equal(page.apiKey, '');
  page.page = 'list'; page.configurationRequest = JSON.stringify({ kind: 'modelLogin', provider: 'openai' }); page.applyConfigurationRequest();
  assert.equal(page.page, 'list'); assert.equal(page.error, zh('settings_select_a_provider_that_supports_chatgpt_sign_in_124'));
});


test('all providers open clean default forms without a name or a separate account creation step', () => {
  for (const profile of catalog.agentProviderProfiles().filter(item => item.id !== 'openai-codex')) {
    const { page } = harness(); page.open(profile.id);
    assert.equal(page.provider, profile.id);
    assert.equal(page.baseUrl, profile.baseUrl); assert.equal('model' in page.input(), false);
    assert.equal(page.editorStatus().dirty, false); assert.equal(page.canSave(), false);
    assert.equal('name' in page.input(), false);
    assert.equal(page.providerStatus(profile.id), zh('settings_not_configured_130'));
    page.back(); assert.equal(page.page, 'list');
  }
});

test('wide and narrow entry both show the provider card gallery', async () => {
  for (const width of [390, 715]) {
    const saved = account('moonshotai-cn'), { page } = harness([saved]); page.viewportWidth = width;
    await page.initialize();
    assert.equal(page.page, 'list');
    assert.equal(page.selectedId, '');
    assert.equal(page.visibleProfiles()[0].id, saved.provider);
    assert.equal(page.providerStatus('moonshotai-cn'), zh('settings_configured_129'));
    assert.equal(page.providerStatus('deepseek'), zh('settings_not_configured_130'));
  }
});

test('switching providers keeps separate drafts and immediately opens the requested provider', () => {
  const { page } = harness(); page.open('deepseek');
  page.baseUrl = 'https://gateway.example.test/v1'; page.apiKey = 'pending-fixture';
  page.tryLeave(0, 'kimi-coding');
  assert.equal(page.provider, 'kimi-coding');
  page.tryLeave(0, 'deepseek'); assert.equal(page.apiKey, 'pending-fixture');
  assert.equal(page.baseUrl, 'https://gateway.example.test/v1');
  page.tryLeave(0, 'kimi-coding');
  assert.equal(page.provider, 'kimi-coding'); assert.equal(page.apiKey, '');
  assert.equal(page.baseUrl, model.defaultAgentBaseUrl('kimi-coding'));
  assert.equal('model' in page.input(), false);
  assert.equal(page.editorStatus().dirty, false);
});

test('a provider key can be saved without a name and clearing it leaves the provider selected but unconfigured', async () => {
  const { page, calls } = harness(); page.open('deepseek');
  page.apiKey = 'fixture-key'; assert.equal(page.canSave(), true);
  await page.save();
  assert.equal(calls.saves.length, 1); assert.equal('name' in calls.saves[0].input, false);
  assert.equal(page.providerStatus('deepseek'), zh('settings_configured_129')); assert.equal(page.editorStatus().dirty, false);
  const id = page.selectedId; await page.remove();
  assert.deepEqual(calls.deletes, [id]); assert.equal(page.provider, 'deepseek');
  assert.equal(page.page, 'detail'); assert.equal(page.providerStatus('deepseek'), zh('settings_not_configured_130'));
  assert.equal(page.apiKey, ''); assert.equal(page.canSave(), false); assert.equal(page.editorStatus().dirty, false);
});

test('failed credential writes retain the complete draft for retry, successful writes clear the plaintext key', async () => {
  const { page, store, calls } = harness(); page.open('deepseek');
  page.apiKey = 'fixture-key'; page.baseUrl = 'https://gateway.example.test/v1';
  const save = store.save; store.save = async () => { throw Error('设备认证未完成'); };
  await page.save();
  assert.equal(page.apiKey, 'fixture-key'); assert.equal(page.baseUrl, 'https://gateway.example.test/v1');
  assert.equal(page.editorStatus().dirty, true); assert.equal(page.busy, false); assert.equal(page.operation, '');
  assert.equal(page.error, '设备认证未完成');
  store.save = save; await page.save();
  assert.equal(calls.saves.length, 1); assert.equal(page.apiKey, ''); assert.equal(page.editorStatus().dirty, false);
});

test('invalid endpoints and provider-specific fields show inline errors before credential storage is requested', async () => {
  const { page, calls } = harness(); page.open('deepseek'); page.apiKey = 'fixture-key';
  page.baseUrl = 'not-a-url'; await page.save();
  assert.match(page.urlError, /URL/); assert.equal(calls.saves.length, 0); assert.equal(page.apiKey, 'fixture-key');
  page.open('cloudflare-workers-ai'); page.apiKey = 'fixture-token'; await page.save();
  assert.match(page.configError, /Account ID/); assert.equal(calls.saves.length, 0);
  page.config = { cloudflareAccountId: 'a'.repeat(32) }; await page.save();
  assert.equal(calls.saves.length, 1); assert.equal(page.configError, '');
});

test('API Key validation errors remain next to the field and disappear when another provider opens', async () => {
  const { page, store } = harness(); page.open('deepseek'); page.apiKey = 'fixture key';
  store.save = async () => { throw Error('请检查供应商和 API Key'); };
  await page.save();
  assert.match(page.keyError, /API Key/); assert.equal(page.error, ''); assert.equal(page.apiKey, 'fixture key');
  page.open('openai'); assert.equal(page.keyError, ''); assert.equal(page.apiKey, '');
});

test('existing configuration editing preserves its ID and keeps the encrypted key unless the endpoint changes', async () => {
  const saved = account(), { page, calls } = harness([saved]); page.open(saved.provider);
  page.baseUrl += '/';
  assert.equal(page.selectedId, saved.id); assert.equal(page.canKeepKey(), true); assert.equal(page.canSave(), true);
  await page.save(); assert.equal(calls.saves[0].key, ''); assert.equal(calls.saves[0].input.id, saved.id);
  page.baseUrl = 'https://gateway.example.test/v1';
  assert.equal(page.canKeepKey(), false); assert.equal(page.canSave(), false);
  await page.save(); assert.equal(calls.saves.length, 1);
  page.apiKey = 'gateway-fixture'; assert.equal(page.canSave(), true);
});

test('unsupported and dirty forms cannot invoke a verification request', async () => {
  for (const profile of catalog.agentProviderProfiles().filter(item => item.id !== 'openai-codex')) {
    const saved = account(profile.id), { page, calls } = harness([saved]); page.open(saved.provider);
    page.baseUrl += '/unsaved'; await page.verify(); assert.equal(calls.verifies.length, 0);
    page.discardDraft(); await page.verify();
    assert.equal(calls.verifies.length, profile.validationSupported ? 1 : 0, profile.id);
    assert.equal(calls.validations.length, profile.validationSupported ? 1 : 0, profile.id);
    assert.equal(page.busy, false);
  }
});

test('read failures expose the storage preservation reason and do not replace configurations', async () => {
  const saved = account(), { page, calls, failRead } = harness([saved]);
  failRead('配置数据损坏，原文件已保留'); await page.initialize();
  assert.match(page.error, /原文件已保留/); assert.deepEqual(plain(page.items), [saved]);
  assert.equal(calls.saves.length, 0); assert.equal(calls.deletes.length, 0);
});

test('folding, pending saves and outer navigation preserve the selected provider and draft', () => {
  const { page, calls } = harness(); page.open('minimax-cn'); page.apiKey = 'draft-fixture';
  const draft = plain(page.input());
  for (const width of [715, 390, 715]) { page.viewportWidth = width; assert.deepEqual(plain(page.input()), draft); }
  page.tryLeave(7, ''); assert.deepEqual(calls.leaveAllowed, [7]);
  assert.deepEqual(calls.leaveCancelled, []);
  // A pending save holds the page's own views but never blocks leaving settings.
  page.busy = true; page.tryLeave(0, 'kimi-coding'); page.tryLeave(8, '');
  assert.deepEqual(plain(page.input()), draft); assert.deepEqual(calls.leaveCancelled, []); assert.deepEqual(calls.leaveAllowed, [7, 8]);
  assert.equal(page.apiKey, 'draft-fixture');
});

test('back returns to the card gallery before exiting the category at every width', () => {
  for (const width of [390, 715]) {
    const { page, calls } = harness(); page.viewportWidth = width; page.open('deepseek'); page.back();
    assert.equal(page.page, 'list'); assert.equal(calls.closes, 0);
    page.back(); assert.equal(calls.closes, 1);
  }
});

test('the account list Scroll stays mounted through folding and only its layout visibility changes', () => {
  // A conditional parent would destroy the native Scroll and its position. Extract the actual
  // unconditional node and execute its modifiers instead of mirroring the layout calculation.
  const scroll = source.match(/Row\(\)\s*\{\s*(Scroll\([^\n]*?\)\s*\{\s*this\.providerList\(\)\s*\}[\s\S]*?)\n\s*if \(this\.page === 'detail'\) this\.content\(\)/)?.[1];
  assert.ok(scroll, 'The list Scroll must be a direct, unconditional child of the layout Row');
  const expression = scroll.replace(/Scroll\([^\n]*?\)\s*\{\s*this\.providerList\(\)\s*\}/, 'Scroll()');
  const evaluate = new Function('Scroll', 'Visibility', 'Alignment', '$r',
    'return function () { return ' + expression + '; };');
  const attributes = {};
  const node = new Proxy({}, { get: (_, property) => value => { attributes[property] = value; return node; } });
  const render = evaluate(() => node, { Visible: 'visible', None: 'none' }, { TopStart: 'top-start' }, value => value);
  const { page } = harness(); page.open('deepseek'); page.apiKey = 'pending-key';
  const draft = plain(page.input());
  for (const width of [1000, 350, 1000]) {
    page.viewportWidth = width; render.call(page);
    assert.equal(attributes.visibility, 'none');
    assert.deepEqual(plain(page.input()), draft); assert.equal(page.apiKey, 'pending-key');
  }
  page.viewportWidth = 350; page.page = 'list'; render.call(page);
  assert.equal(attributes.visibility, 'visible');
});


test('retired model metadata does not block saving provider credentials or enter the saved input', async () => {
  const saved = { ...account(), model: 'custom-fixture-model' }, { page, calls } = harness([saved]); page.open(saved.provider);
  assert.equal('model' in page.input(), false);
  assert.equal(page.canSave(), true); assert.equal(page.editorStatus().dirty, false);
  await page.save();
  assert.equal(calls.saves[0].input.id, saved.id); assert.equal(calls.saves[0].key, '');
  assert.equal('model' in calls.saves[0].input, false);
});


test('card search and configured filter preserve the active editor draft', () => {
  const { page } = harness([account('deepseek'), account('moonshotai-cn')]);
  page.open('cloudflare-ai-gateway');
  page.config = model.withAgentConfigValue(page.config, 'cloudflareAccountId', 'draft-account');
  page.config = model.withAgentConfigValue(page.config, 'cloudflareGatewayId', 'draft-gateway');
  page.apiKey = 'pending-fixture';
  const draft = plain(page.input());
  page.search = 'DEEPSEEK';
  assert.deepEqual(Array.from(page.visibleProfiles(), item => item.id), ['deepseek']);
  page.search = '';
  for (const width of [390, 715, 1200, 390]) {
    page.viewportWidth = width;
    assert.deepEqual(plain(page.input()), draft); assert.equal(page.apiKey, 'pending-fixture');
  }
  page.back(); assert.equal(page.page, 'list');
  page.open('cloudflare-ai-gateway'); assert.deepEqual(plain(page.input()), draft);
  page.search = 'nothing-matches'; assert.equal(page.visibleProfiles().length, 0);
});

test('changing cloud routing fields requires a new key and is protected when leaving', () => {
  const saved = account('cloudflare-ai-gateway'), { page, calls } = harness([saved]);
  page.open(saved.provider); assert.equal(page.canKeepKey(), true);
  page.config = model.withAgentConfigValue(page.config, 'cloudflareAccountId', 'b'.repeat(32));
  assert.equal(page.editorStatus().dirty, true); assert.equal(page.canKeepKey(), false); assert.equal(page.canSave(), false);
  page.tryLeave(9, ''); assert.deepEqual(calls.leaveAllowed, [9]);
  assert.equal(model.agentConfigValue(page.config, 'cloudflareAccountId'), 'b'.repeat(32));
});


test('configured landing and searchable add catalog preserve drafts without a third navigation column', () => {
  const { page, calls } = harness([account('deepseek'), account('openai')]);
  assert.deepEqual(new Set(Array.from(page.displayedProfiles(), item => item.id)), new Set(['deepseek', 'openai']));
  page.openCatalog(); assert.equal(page.page, 'catalog'); assert.equal(page.editorStatus().dirty, false);
  assert.equal(page.displayedProfiles().length, catalog.agentProviderProfiles().filter(item => item.id !== 'openai-codex').length);
  page.search = 'moonshot';
  assert.ok(page.displayedProfiles().length > 0); assert.ok(page.displayedProfiles().every(item => item.id.includes('moonshot')));
  page.tryLeave(31, ''); assert.deepEqual(calls.leaveAllowed, [31]);
  page.open('openai'); page.apiKey = 'pending-fixture'; page.back(); assert.equal(page.page, 'catalog');
  page.open('openai'); assert.equal(page.apiKey, 'pending-fixture');
});


test('Codex login opens a dedicated panel without API key metadata or resetting a pending key draft', () => {
  const { page } = harness(); page.open('deepseek'); page.apiKey = 'pending-key';
  page.tryLeave(0, 'openai-codex'); assert.equal(page.page, 'codex'); assert.equal(page.apiKey, '');
  page.tryLeave(0, 'deepseek'); assert.equal(page.apiKey, 'pending-key');
  page.foreground = false; page.foregroundChanged(); assert.equal(page.apiKey, 'pending-key');
  page.tryLeave(0, 'openai-codex'); assert.equal(page.page, 'codex'); assert.equal(page.apiKey, '');
  assert.equal(page.editorStatus().dirty, false);
  page.back(); assert.equal(page.page, 'list'); assert.equal(page.showCodexCard(), false);
  page.openCatalog(); assert.equal(page.showCodexCard(), true);
});

test('Codex machine drafts and pending saves never block leaving settings', () => {
  const { page, calls } = harness(); page.open('openai-codex');
  page.codexEditor = { dirty: true, busy: false }; page.tryLeave(91, '');
  assert.equal(page.codexEditor.dirty, true); assert.deepEqual(calls.leaveCancelled, []);
  page.tryLeave(92, ''); assert.deepEqual(calls.leaveAllowed, [91, 92]);
  page.codexEditor = { dirty: true, busy: true }; page.tryLeave(93, '');
  assert.deepEqual(calls.leaveCancelled, []); assert.deepEqual(calls.leaveAllowed, [91, 92, 93]);
});

test('OAuth progress and catalog search reflect a resumable login while API key forms retain their draft', async () => {
  const { page } = harness([account()]); page.open('deepseek'); page.apiKey = 'draft-value';
  page.codexLogin = { status: 'pending' }; assert.equal(page.codexStatus(), zh('settings_waiting_for_browser_authorization_1'));
  assert.equal(page.showCodexCard(), false);
  await page.refreshAccounts(); assert.equal(page.apiKey, 'draft-value'); assert.equal(page.page, 'detail');
  page.page = 'catalog'; page.search = 'chatgpt'; assert.equal(page.showCodexCard(), true);
  page.search = 'deepseek'; assert.equal(page.showCodexCard(), false);
  page.page = 'list'; page.items = [account('openai-codex')];
  assert.equal(page.showCodexCard(), true); assert.equal(page.codexStatus(), zh('settings_signed_in_to_chatgpt_3'));
  page.items = []; assert.equal(page.showCodexCard(), false);
  page.openCatalog(); assert.equal(page.showCodexCard(), true);
});


test('a late initial list read cannot replace a newer authorization notification', async () => {
  const { page, store } = harness(); const reads = [];
  store.list = () => new Promise(resolve => reads.push(resolve));
  const first = page.initialize(); const latest = page.refreshAccounts();
  reads[1]([account('openai')]); await latest; reads[0]([]); await first;
  assert.deepEqual(Array.from(page.items, item => item.provider), ['openai']); assert.equal(page.busy, false);
});

test('provider details return to their source catalog with search preserved across folding',()=>{
 const {page,calls}=harness();page.openCatalog();page.search='openai';page.open('openai-codex');
 for(const width of [390,940,390])page.viewportWidth=width;
 page.back();assert.equal(page.page,'catalog');assert.equal(page.search,'openai');assert.equal(calls.closes,0);
 page.open('openai');page.apiKey='unsaved';page.back();assert.equal(page.page,'catalog');
 assert.equal(page.page,'catalog');assert.equal(page.search,'openai');page.back();assert.equal(page.page,'list');
});

test('model account drafts survive remount with their original revision and never overwrite a newer configuration', async () => {
  const saved = account(), h = harness([saved]); h.page.open(saved.provider);
  h.page.baseUrl = 'https://draft.test/v1'; h.page.apiKey = 'private draft key'; h.page.reportEditorState(); h.page.aboutToDisappear();
  assert.equal(h.calls.saves.length, 0); assert.equal(h.page.apiKey, '');
  const resumed = new h.page.constructor(); await resumed.initialize();
  assert.equal(resumed.page, 'detail'); assert.equal(resumed.apiKey, 'private draft key'); assert.equal(resumed.baseUrl, 'https://draft.test/v1');
  resumed.items = [{ ...saved, updatedAt: 5000 }]; await resumed.save();
  assert.equal(h.calls.saves.length, 0); assert.match(resumed.error, /其他地方更新/); assert.equal(resumed.apiKey, 'private draft key');
  resumed.discardDraft(); assert.equal(resumed.apiKey, ''); assert.equal(resumed.baseUrl, saved.baseUrl);
  assert.equal(h.drafts.keys('accounts/draft/').length, 0);
});
