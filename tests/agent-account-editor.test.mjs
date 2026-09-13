import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';
import { loadEts } from './helpers/ets-loader.mjs';

const require = createRequire(import.meta.url);
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js');
const catalog = loadEts('entry/src/main/ets/model/AgentProviderCatalog.ets');
const model = loadEts('entry/src/main/ets/model/AgentAccount.ets', { './AgentProviderCatalog': catalog });
const editor = loadEts('entry/src/main/ets/model/EditorStatus.ets');
const source = readFileSync(new URL('../entry/src/main/ets/components/AgentAccountsPage.ets', import.meta.url), 'utf8');
// Run the component's real controller; ArkUI-only builders and state decorators do not execute in Node.
const logic = source
  .replace(/^  @Builder\b[\s\S]*?^  }\r?$/gm, '')
  .replace(/^  build\(\) \{[\s\S]*?^  }\r?$/gm, '')
  .replace(/@(StorageProp|Watch)\([^\r\n)]*\)[ \t]*/g, '')
  .replace(/@(Component|State|Prop)\b[ \t]*/g, '')
  .replace(/export struct AgentAccountsPage\s*\{/m, 'export class AgentAccountsPage {');
assert.equal(/^\s*@\w+/m.test(logic), false, 'New ArkUI decorators need an explicit controller extraction update');
const compiled = ts.transpileModule(logic, {
  fileName: 'AgentAccountsPage.logic.ts',
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }, reportDiagnostics: true
});
assert.deepEqual(compiled.diagnostics.filter(item => item.category === ts.DiagnosticCategory.Error), []);
const plain = value => JSON.parse(JSON.stringify(value));
function account(provider = 'deepseek') {
  return { id: 'saved-' + provider, name: 'Development', provider,
    baseUrl: model.defaultAgentBaseUrl(provider) || 'https://legacy.example.test/v1',
    model: model.defaultAgentModel(provider) || 'legacy-model', credentialId: 'credential-existing',
    validation: 'unverified', validatedAt: 0, createdAt: 1000, updatedAt: 1000 };
}
function harness(initial = []) {
  let items = structuredClone(initial), nextId = 0;
  const calls = { saves: [], verifies: [], validations: [], deletes: [], editor: [], closes: 0, leaveAllowed: [], leaveCancelled: [] };
  const store = {
    async list() { return structuredClone(items); },
    async save(input, key) {
      calls.saves.push({ input: plain(input), key });
      const saved = { ...plain(input), credentialId: 'credential-fixture', validation: 'unverified', validatedAt: 0,
        createdAt: 1000, updatedAt: 1001 };
      items = [...items.filter(item => item.id !== saved.id), saved];
      return saved;
    },
    async setValidation(...args) { calls.validations.push(plain(args)); },
    async remove(id) { calls.deletes.push(id); items = items.filter(item => item.id !== id); }
  };
  const dependencies = {
    '../model/AgentAccount': model, '../model/AgentProviderCatalog': catalog, '../model/EditorStatus': editor,
    '@kit.IMEKit': { inputMethod: { getController: () => ({ stopInputSession: async () => {} }) } },
    '../service/agent/AgentAccountRuntime': { AgentAccountRuntime: { configure() {}, store: () => store, newId: () => 'new-' + ++nextId } }
  };
  const result = { exports: {} };
  runInNewContext(compiled.outputText, { exports: result.exports, require(name) {
    assert.ok(name in dependencies, 'Unexpected runtime dependency: ' + name); return dependencies[name];
  } });
  const page = new result.exports.AgentAccountsPage();
  page.items = structuredClone(items);
  page.onEditorState = status => calls.editor.push(plain(status));
  page.onClose = () => { calls.closes++; };
  page.onLeaveAllowed = id => calls.leaveAllowed.push(id);
  page.onLeaveCancelled = id => calls.leaveCancelled.push(id);
  page.onVerify = async value => { calls.verifies.push(plain(value)); return 'verified'; };
  return { page, calls };
}

test('a newly opened account defaults to the domestic catalog without becoming a dirty form', () => {
  const { page } = harness();
  page.open('new');
  assert.equal(page.provider, model.DEFAULT_AGENT_PROVIDER);
  assert.equal(page.baseUrl, model.defaultAgentBaseUrl(model.DEFAULT_AGENT_PROVIDER));
  assert.equal(page.model, model.defaultAgentModel(model.DEFAULT_AGENT_PROVIDER));
  assert.equal(page.editorStatus().dirty, false);
  assert.equal(page.canSave(), false);
  assert.equal(page.providerOptions().length, 9);
  assert.equal(page.providerOptions().some(item => /Anthropic|OpenAI/.test(item.value)), false);
  assert.equal(page.modelOptions()[page.modelIndex()].value, page.model);
  page.back();
  assert.equal(page.leaveConfirm, false);
  assert.equal(page.page, 'list');
});

test('changing provider replaces endpoint and model, and discards a pending key', () => {
  const { page } = harness(); page.open('new');
  page.name = 'Personal'; page.baseUrl = 'https://gateway.example.test/v1'; page.apiKey = 'pending-fixture';
  const index = catalog.AGENT_PROVIDER_PROFILES.findIndex(item => item.id === 'kimi-coding');
  page.selectProviderIndex(index);
  assert.equal(page.provider, 'kimi-coding');
  assert.equal(page.baseUrl, model.defaultAgentBaseUrl('kimi-coding'));
  assert.equal(page.model, model.defaultAgentModel('kimi-coding'));
  assert.equal(page.apiKey, ''); assert.equal(page.canSave(), false);
  page.apiKey = 'replacement-fixture';
  page.selectProviderIndex(index);
  assert.equal(page.apiKey, 'replacement-fixture', 'reselecting the same provider does not discard input');
  const before = plain(page.input()); page.selectProviderIndex(-1); page.selectModelIndex(999);
  assert.deepEqual(plain(page.input()), before);
});

test('legacy accounts remain inspectable and deletable, but cannot save or verify until explicitly converted', async () => {
  for (const provider of ['anthropic', 'openai', 'openai-compatible']) {
    const saved = account(provider), { page, calls } = harness([saved]); page.open(saved.id);
    assert.equal(page.providerIndex(), -1); assert.equal(page.model, 'legacy-model');
    assert.equal(page.editorStatus().dirty, false); assert.equal(page.canKeepKey(), false);
    page.apiKey = 'legacy-input-fixture';
    await page.save(); await page.verify();
    assert.equal(calls.saves.length, 0); assert.equal(calls.verifies.length, 0);
    page.selectProvider('deepseek');
    assert.equal(page.apiKey, ''); assert.equal(page.canKeepKey(), false); assert.equal(page.canSave(), false);
    assert.equal(page.selected().provider, provider, 'draft conversion does not mutate the saved account');
    page.apiKey = 'new-provider-fixture'; await page.save();
    assert.equal(calls.saves.length, 1); assert.equal(calls.saves[0].key, 'new-provider-fixture');
    assert.equal(calls.saves[0].input.provider, 'deepseek');
    const remove = harness([saved]); remove.page.open(saved.id); await remove.page.remove();
    assert.deepEqual(remove.calls.deletes, [saved.id]);
  }
});

test('an unchanged domestic endpoint can preserve the saved key; changed endpoints require a new key', async () => {
  const saved = account(), { page, calls } = harness([saved]); page.open(saved.id);
  page.name = 'Renamed'; page.baseUrl += '/';
  assert.equal(page.canKeepKey(), true); assert.equal(page.canSave(), true);
  await page.save(); assert.equal(calls.saves[0].key, '');
  page.baseUrl = 'https://gateway.example.test/v1';
  assert.equal(page.canKeepKey(), false); assert.equal(page.canSave(), false);
  await page.save(); assert.equal(calls.saves.length, 1);
  page.apiKey = 'gateway-fixture'; assert.equal(page.canSave(), true);
});

test('unsupported list probes and dirty forms never invoke verification; supported probes retain request safeguards', async () => {
  for (const profile of catalog.AGENT_PROVIDER_PROFILES) {
    const saved = account(profile.id), { page, calls } = harness([saved]); page.open(saved.id);
    page.model += '-unsaved'; await page.verify(); assert.equal(calls.verifies.length, 0);
    page.open(saved.id); await page.verify();
    assert.equal(calls.verifies.length, profile.validationSupported ? 1 : 0, profile.id);
    assert.equal(calls.validations.length, profile.validationSupported ? 1 : 0, profile.id);
    if (profile.validationSupported) assert.match(page.notice, /已读取供应商模型列表/);
    assert.equal(page.busy, false);
  }
});

test('folding and guarded navigation preserve the editing route and draft', () => {
  const { page, calls } = harness(); page.open('new');
  page.name = 'Draft'; page.apiKey = 'draft-fixture';
  const before = plain(page.input());
  page.viewportWidth = 1000; assert.equal(page.split(), true);
  page.viewportWidth = 350; assert.equal(page.split(), false);
  assert.deepEqual(plain(page.input()), before); assert.equal(page.apiKey, 'draft-fixture');
  page.tryLeave(7, ''); assert.equal(page.leaveConfirm, true);
  page.selectProvider('kimi-coding'); assert.deepEqual(plain(page.input()), before);
  page.cancelLeave(); assert.deepEqual(calls.leaveCancelled, [7]);
  page.busy = true; page.selectProvider('kimi-coding'); page.tryLeave(8, '');
  assert.deepEqual(plain(page.input()), before); assert.deepEqual(calls.leaveCancelled, [7, 8]);
});

test('a retired saved model is displayed until the user explicitly picks a catalog model', () => {
  const saved = { ...account(), model: 'retired-fixture-model' }, { page } = harness([saved]); page.open(saved.id);
  assert.equal(page.model, saved.model); assert.equal(page.modelIndex(), -1); assert.equal(page.canSave(), false);
  assert.equal(page.editorStatus().dirty, false);
  page.selectModelIndex(0);
  assert.equal(page.model, model.agentProviderModels(page.provider)[0].id);
  assert.equal(page.canKeepKey(), true); assert.equal(page.canSave(), true); assert.equal(page.editorStatus().dirty, true);
});
