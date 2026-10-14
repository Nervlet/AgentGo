import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

function harness() {
  const storage = new Map(), handlers = new Map(), calls = [];
  class Ability { callee = { on: (name, handler) => handlers.set(name, handler), off: name => handlers.delete(name) }; context = { filesDir: '/app-data' }; }
  const noop = () => {};
  const { default: EntryAbility } = loadEts('entry/src/main/ets/entryability/EntryAbility.ets', {
    '@kit.AbilityKit': { UIAbility: Ability, AbilityConstant: { LaunchReason: { CALL: 2 } } },
    '@kit.ArkWeb': { webview: {} }, '@kit.PerformanceAnalysisKit': { hilog: { info: noop, warn: noop } },
    BuildProfile: { default: { DEBUG: false } },
    '../app/TaskSurfaceRuntime': { TaskSurfaceRuntime: { refreshCard: async (...args) => calls.push(args) } },
    '../app/LanguageRuntime': { LanguageRuntime: { configure: noop, refresh: noop, attach: noop } },
    '../app/AppAppearanceRuntime': { AppAppearanceRuntime: { configure: noop } },
    '../app/AppZoomRuntime': { AppZoomRuntime: { configure: noop } },
    '../app/MembershipRuntime': { MembershipRuntime: { configure: noop } },
    '../core/network/NetworkProxyRuntime': { NetworkProxyRuntime: { configure: noop } },
    '../core/plugins/CuratedPluginRuntime': { CuratedPluginRuntime: { dispose: noop, setDiagnosticHandler: noop } },
    '../features/settings/service/AppDiagnosticsRuntime': { AppDiagnosticsRuntime: { configure: noop } },
    '../app/ApplicationRuntime': {}, '../features/workspace/service/WorkspaceRuntime': {},
    '../core/credentials/CredentialRuntime': {}, '../core/agent/AgentAccountRuntime': {}, '../app/WorkbenchWindowController': {},
    '../core/application/TaskSurfaceNavigation': loadEts('entry/src/main/ets/core/application/TaskSurfaceNavigation.ets')
  }, { AppStorage: { setOrCreate: (key, value) => storage.set(key, value) } });
  return { ability: new EntryAbility(), storage, handlers, calls };
}

test('native background refresh never queues foreground navigation and only passes a validated card ID', async () => {
  const h = harness(); h.ability.onCreate({ parameters: { formId: '123' } }, { launchReason: 2 });
  assert.equal(h.storage.size, 0);
  const handler = h.handlers.get('refreshTaskCard'); assert.ok(handler);
  handler({ readString: () => '{"formId":"123","prompt":"do not send"}' });
  handler({ readString: () => '{"formId":"../bad"}' });
  await Promise.resolve(); assert.deepEqual(h.calls, [['/app-data', '123']]); assert.equal(h.storage.size, 0);
  h.ability.onNewWant({ parameters: { formId: '123' } }, { launchReason: 2 }); assert.equal(h.storage.size, 0);
});

test('ordinary card headings and edit actions still reach the foreground request channels', () => {
  const h = harness(); h.ability.onCreate({ parameters: { params: '{"taskSurfaceList":"pinned"}' } }, { launchReason: 0 });
  assert.equal(h.storage.get('taskSurfaceOpenList'), 'pinned');
  h.ability.onNewWant({ parameters: { formId: '123' } }, { launchReason: 0 });
  assert.equal(h.storage.get('taskSurfaceOpenEditorId'), '123');
});
