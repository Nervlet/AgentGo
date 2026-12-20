import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from './ets-loader.mjs';
import { compileArkUIController } from './arkui-controller.mjs';
import { loadEts } from './ets-loader.mjs';

const source = readFileSync(new URL('../../entry/src/main/ets/features/terminal/components/TerminalPane.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'TerminalPane');
const preferences = loadEts('entry/src/main/ets/core/settings/TerminalPreferences.ets');
const bridge = loadEts('entry/src/main/ets/features/terminal/service/TerminalBridge.ets', {
  '../../../core/settings/TerminalPreferences': preferences
});
const frame = loadEts('entry/src/main/ets/shared/model/FrameUpdate.ets', { '@kit.ArkUI': { FrameCallback: class {} } });
const pinch = loadEts('entry/src/main/ets/shared/model/PinchTracker.ets', {}, {
  TouchType: { Down: 'down', Move: 'move', Up: 'up', Cancel: 'cancel' }
});
export const flushTerminalTasks = async () => { for (let i = 0; i < 12; i++) await Promise.resolve(); };
const plain = value => JSON.parse(JSON.stringify(value));

export function terminalPaneHarness(deviceType = 'phone', overrides = {}) {
  const calls = { focus: 0, keyboard: 0, handled: [], code: [], saves: [], copied: [], toasts: [] }, timers = new Map(), frames = [];
  let sequence = 0, pane, saved = preferences.defaultTerminalPreferences();
  const behavior = { script: async () => 'true', keyboard: async () => {}, save: () => {}, copy: async () => {} };
  class Controller {
    requestFocus() { calls.focus++; }
    runJavaScript(code) { calls.code.push(code); return code.includes('focus()') ? behavior.script(code) : Promise.resolve(''); }
  }
  const dependencies = {
    '@kit.BasicServicesKit': { deviceInfo: { deviceType } },
    '@kit.ArkWeb': { webview: { WebviewController: Controller } },
    '@kit.IMEKit': { inputMethod: { getController: () => ({ showTextInput: () => { calls.keyboard++; return behavior.keyboard(); }, stopInputSession: async () => {} }) } },
    '../../../core/settings/TerminalPreferences': preferences,
    '../../../app/ApplicationRuntime': { ApplicationRuntime: { settings: () => ({ saveTerminal(value) {
      calls.saves.push(plain(value)); behavior.save(value); saved = plain(value); pane.appearance = plain(value); pane.syncAppearance();
    } }) } },
    '../../../shared/model/FrameUpdate': frame,
    '../service/TerminalBridge': bridge,
    '../service/TerminalClipboard': { writeTerminalSelection: async text => { calls.copied.push(text); await behavior.copy(); } },
    '../../../shared/model/PinchTracker': pinch,
    '../service/TerminalViewStateStore': loadEts('entry/src/main/ets/features/terminal/service/TerminalViewStateStore.ets'),
    '../service/TerminalLinkService': { validateTerminalLink: () => undefined },
    '../../../core/credentials/CredentialRuntime': { CredentialRuntime: { vault: () => ({ list: async () => [] }) } },
    '../../../core/workspace/TerminalRuntime': { TerminalRuntime: { manager: () => ({
      state: () => pane.state, history: () => [], subscribe() {}, unsubscribe() {}, setViewVisible() {}, write() { assert.fail('clipboard must not write to SSH'); }
    }), ensureConnected() {} } },
    '../../../core/ssh/SshRuntime': { SshRuntime: { manager: () => ({ setViewVisible() {}, ensureConnected() {} }) } }
  };
  const module = { exports: {} };
  runEts(compiled, { __nativeDependencies: overrides, exports: module.exports, TouchType: { Down: 'down', Move: 'move', Up: 'up', Cancel: 'cancel' },
    require(name) { assert.ok(name in dependencies, name); return dependencies[name]; },
    setTimeout(fn) { timers.set(++sequence, fn); return sequence; }, clearTimeout(id) { timers.delete(id); } });
  pane = new module.exports.TerminalPane(); pane.host = { removed: false }; pane.active = true; pane.state = { phase: 'ready' };
  pane.webReady = true; pane.webPainted = true; pane.onFocusHandled = id => calls.handled.push(id);
  pane.getUIContext = () => ({ getFocusController: () => ({ clearFocus() {} }), getPromptAction: () => ({ showToast: value => calls.toasts.push(value.message) }), postFrameCallback: callback => frames.push(callback) });
  return { pane, calls, behavior, timers, frames, saved: () => plain(saved),
    touch(type, points, changed = points) {
      let consumed = false;
      pane.onFontTouch({ type, touches: points, changedTouches: changed, stopPropagation() { consumed = true; } });
      return consumed;
    },
    request(id) { pane.focusRequest = id; pane.onFocusRequestChanged(); },
    async tick() { const work = [...timers.values()]; timers.clear(); work.forEach(fn => fn()); await flushTerminalTasks(); },
    flushFrames() { const work = frames.splice(0); for (const callback of work) callback.onFrame(0); },
    previews() { return calls.code.filter(code => code.startsWith('window.terminalApi?.setAppearance('))
      .map(code => JSON.parse(code.slice('window.terminalApi?.setAppearance('.length, -1))); }
  };
}
