import { createHash } from 'node:crypto';
import { KeyCode, KeyType } from './key-events.mjs';
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { runInNewContext } from 'node:vm';
import { localizationHarness } from './localization.mjs';
import assert from 'node:assert/strict';
const require = createRequire(import.meta.url);
const candidates = [process.env.NERVLET_TYPESCRIPT,
  fileURLToPath(new URL('../../node_modules/typescript/lib/typescript.js', import.meta.url)),
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js'
].filter(Boolean);
const compiler = candidates.find(existsSync);
if (!compiler) throw new Error('Set NERVLET_TYPESCRIPT to typescript/lib/typescript.js');
const ts = require(compiler);
// Cache only generated code; each load still gets fresh exports, dependencies and VM globals.
const compiled = new Map();
export function compileEts(source, fileName = 'module.ts') {
  const cached = compiled.get(fileName);
  if (cached?.source === source) return cached.outputText;
  const result = ts.transpileModule(source, { fileName, reportDiagnostics: true,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } });
  assert.deepEqual(result.diagnostics.filter(item => item.category === ts.DiagnosticCategory.Error), [], fileName);
  compiled.set(fileName, { source, outputText: result.outputText });
  return result.outputText;
}
/** Settings results reported after their page closes; tests read `values` and may clear it. */
export const settingsBackgroundResults = { values: [], setOrCreate(_key, value) { this.values.push(JSON.parse(value)[1]); } };
// Read deadlines must never keep the test process alive.
const unrefTimeout = (fn, ms) => { const timer = setTimeout(fn, ms); timer.unref?.(); return timer; };
/** Shared native-resource boundary for model and ArkUI controller tests. */
export function runEts(code, globals = {}) {
  const state = globals.__testLocaleState ?? { language: globals.__testLocale ?? 'zh-CN' };
  const native = localizationHarness(state);
  const models = globals.__testModels ?? new Map();
  const agentModel = name => {
    const key = name.split('/').at(-1);
    const dependencies = key === 'AgentAccount' ? { './AgentProviderCatalog': agentModel('AgentProviderCatalog') } :
      key === 'AgentModelChoice' ? { './AgentAccount': agentModel('AgentAccount'), '@kit.CryptoArchitectureKit': {
        cryptoFramework: { createMd() { const hash = createHash('sha256'); return {
          updateSync: ({ data }) => hash.update(data), digestSync: () => ({ data: hash.digest() }) }; } } } } :
      key === 'AgentModelPreferences' ? { './AgentModelChoice': agentModel('AgentModelChoice'), './AgentAccount': agentModel('AgentAccount'),
        '../storage/SettingsFile': { readSettingsFile: () => '', writeSettingsFile() {} } } : {};
    if (!models.has(key)) models.set(key, loadEts('entry/src/main/ets/core/agent/' + key + '.ets', dependencies, {
      AppStorage: globals.AppStorage ?? { setOrCreate() {} },
      __testLocaleState: state, __testModels: models,
      setTimeout: globals.setTimeout ?? unrefTimeout, clearTimeout: globals.clearTimeout ?? clearTimeout
    }));
    return models.get(key);
  };
  return runInNewContext(code, { $r: native.resource, KeyType, ...globals, require(name) {
    if (globals.__nativeDependencies && name in globals.__nativeDependencies) return globals.__nativeDependencies[name];
    if (/(?:^|\/)Localization$/.test(name)) return native.localization;
    if (name === 'BuildProfile') return { PRODUCT_NAME: 'dev', BUILD_MODE_NAME: 'debug' };
    if (/(?:^|\/)AgentProviderPolicy$/.test(name)) return agentModel(name);
    if (/(?:^|\/)AppIdentityRuntime$/.test(name)) return { AppIdentityRuntime: { access: () => () => {}, signedIn: () => true,
      configure() {}, foreground() {}, dispose() {}, cancelSignIn() {}, requestSignIn() {}, subscribe: () => () => {} } };
    if (/(?:^|\/)HuaweiIdentity$/.test(name)) return loadEts('entry/src/main/ets/core/identity/HuaweiIdentity.ets');
    if (/(?:^|\/)SyncChanges$/.test(name)) return { SyncChanges: { saved() {}, subscribe: () => () => {} } };
    if (/(?:^|\/)AppKeyboard$/.test(name)) return loadEts('entry/src/main/ets/shared/model/AppKeyboard.ets', { '@kit.InputKit': { KeyCode } });
    if (/(?:^|\/)FrameUpdate$/.test(name)) return loadEts('entry/src/main/ets/shared/model/FrameUpdate.ets', { '@kit.ArkUI': { FrameCallback: class {} } });
    if (/(?:^|\/)WindowLayout$/.test(name)) return loadEts('entry/src/main/ets/shared/model/WindowLayout.ets');
    if (/(?:^|\/)ComponentMetrics$/.test(name)) return loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets');
    if (/(?:^|\/)WindowChrome$/.test(name)) return loadEts('entry/src/main/ets/shared/model/WindowChrome.ets');
    if (/(?:^|\/)FilePreview$/.test(name)) return loadEts('entry/src/main/ets/core/files/FilePreview.ets');
    if (/(?:^|\/)SettingsBackgroundWork$/.test(name)) return loadEts('entry/src/main/ets/features/settings/model/SettingsBackgroundWork.ets', {},
      { __testLocaleState: state, AppStorage: globals.AppStorage ?? settingsBackgroundResults, setTimeout: unrefTimeout, clearTimeout });
    if (/(?:^|\/)(AgentHandshake|RemoteRuntimePolicy|RemoteAgentConnection|AgentModelChoice|AgentModelPreferences|AgentRpcClient)$/.test(name)) return agentModel(name);
    if (/(?:^|\/)RemoteRuntimeUpdates$/.test(name)) {
      const key = 'RemoteRuntimeUpdates';
      if (!models.has(key)) {
        const cache = loadEts('entry/src/main/ets/core/agent/RemoteInstallationCache.ets', {
          '@kit.CoreFileKit': { fileIo: {} }, '@kit.ArkTS': { util: {} }
        });
        models.set(key, loadEts('entry/src/main/ets/core/agent/RemoteRuntimeUpdates.ets', { './RemoteInstallationCache': cache },
          { __testLocaleState: state, __testModels: models, setTimeout: globals.setTimeout ?? unrefTimeout, clearTimeout }));
      }
      return models.get(key);
    }
    if (/(?:^|\/)RemoteAgentMessages$/.test(name)) return loadEts('entry/src/main/ets/core/agent/RemoteAgentMessages.ets', {}, { __testLocaleState: state });
    if (/(?:^|\/)LocalBrowserRuntime$/.test(name)) return loadEts('entry/src/main/ets/core/browser/LocalBrowserRuntime.ets', {
      '@kit.ArkTS': { url: { URL } }, '@kit.BasicServicesKit': { deviceInfo: { deviceType: 'phone' } }
    });
    if (name === '@kit.LocalizationKit') return native.kit;
    if (!globals.require) throw new Error('Unexpected dependency: ' + name);
    return globals.require(name);
  } });
}
export function loadEts(relative, dependencies = {}, globals = {}) {
  const source = readFileSync(new URL('../../' + relative, import.meta.url), 'utf8');
  const code = compileEts(source, relative.replace(/\.ets$/, '.ts'));
  const result = { exports: {} };
  runEts(code, { ...globals, __nativeDependencies: { ...dependencies, ...globals.__nativeDependencies }, exports: result.exports, require(name) {
    if (!(name in dependencies) && (name === './AgentWorkspace' || name === '../agent/AgentWorkspace'))
      return loadEts('entry/src/main/ets/core/agent/AgentWorkspace.ets');
    if (!(name in dependencies)) throw new Error('Unexpected dependency: ' + name);
    return dependencies[name];
  } });
  return result.exports;
}
