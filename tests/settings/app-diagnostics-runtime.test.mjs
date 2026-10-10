import assert from 'node:assert/strict';
import { test } from 'node:test';
import { randomUUID } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
const base = 'entry/src/main/ets/features/settings/';
const T = Date.parse('2026-10-10T12:00:00Z'), DAY = 86400000;
const copy = value => JSON.parse(JSON.stringify(value));
function harness(saved = undefined, product = 'dev') {
  let now = T, text = saved, nextTimer = 0;
  const calls = { writes: [], reports: [], observers: [], watchers: [], removed: [], order: [] }, timers = new Map(), storage = new Map();
  const behavior = { failWrites: false, online: true, networkError: false, receive: async () => {} };
  const model = loadEts(base + 'model/DailyDiagnostics.ets');
  class Reporter {
    async submitDaily(report) { calls.order.push('network'); calls.reports.push(copy(report)); await behavior.receive(); }
    dispose() {}
  }
  const { AppDiagnosticsRuntime: runtime } = loadEts(base + 'service/AppDiagnosticsRuntime.ets', {
    '@kit.AbilityKit': { errorManager: { on(type, observer) { calls.observers.push({ type, observer }); }, off() {} } },
    '@kit.PerformanceAnalysisKit': { hiAppEvent: { domain: { OS: 'OS' }, event: { APP_CRASH: 'APP_CRASH', APP_FREEZE: 'APP_FREEZE' },
      addWatcher(watcher) { calls.watchers.push(watcher); return {}; }, removeWatcher(watcher) { calls.removed.push(watcher); } } },
    '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion: 26, deviceType: 'phone' } },
    '@kit.NetworkKit': { connection: { async hasDefaultNet() { if (behavior.networkError) throw Error('permission'); return behavior.online; } } },
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID } },
    BuildProfile: { default: { PRODUCT_NAME: product } },
    '../../../core/storage/SettingsFile': { readSettingsFile: () => text, writeSettingsFile(path, value) {
      calls.order.push('disk'); if (behavior.failWrites) throw Error('disk full /private/path');
      text = value; calls.writes.push({ path, value: copy(JSON.parse(value)) });
    } },
    '../model/BuildVersions': { BuildVersions: { appVersion: '1.0.0', appBuild: '1000000', appSourceSha256: 'a'.repeat(64) } },
    '../model/DailyDiagnostics': model,
    './FeedbackReporter': { FeedbackReporter: Reporter }
  }, { Date: class extends Date { static now() { return now; } },
    AppStorage: { setOrCreate: (key, value) => storage.set(key, value) },
    setTimeout: (callback, delay) => { const id = ++nextTimer; timers.set(id, { callback, delay }); return id; },
    clearTimeout: id => timers.delete(id) });
  runtime.configure({ filesDir: '/sandbox' });
  return { runtime, calls, behavior, timers, storage, now: value => { now = value; }, text: () => text,
    saved: () => text ? JSON.parse(text) : undefined };
}
function collect(h) { h.runtime.setEnabled(true); h.now(T + 1); h.runtime.record('APP_WINDOW_FAILED', true); h.now(T + DAY); }

test('default-off startup, lifecycle and faults perform no collection, registration or upload', async () => {
  const h = harness(); h.runtime.foreground(true); h.runtime.record('APP_WINDOW_FAILED'); await h.runtime.pump(); h.runtime.dispose();
  assert.equal(h.calls.observers.length, 0); assert.equal(h.calls.watchers.length, 0); assert.equal(h.calls.reports.length, 0);
  assert.equal(h.calls.writes.length, 0); assert.equal(h.timers.size, 0);
});

test('only opt-in registers observers; fatal crash handling remains owned by the operating system', () => {
  const h = harness(); h.runtime.setEnabled(true);
  assert.deepEqual(h.calls.observers.map(value => value.type), ['unhandledRejection']); assert.equal(h.calls.watchers.length, 1);
  h.calls.observers[0].observer(Error('chat, token, command and private contents'), Promise.resolve());
  assert.equal(h.runtime.model.state.buckets[0].groups[0].code, 'APP_UNHANDLED_REJECTION');
  assert.equal(JSON.stringify(h.runtime.model.state).includes('private'), false);
  h.runtime.setEnabled(false); assert.equal(h.runtime.model.state.buckets.length, 0); assert.equal(h.calls.removed.length, 1);
  assert.equal(h.storage.get('appDailyDiagnosticsEnabled'), false);
});

test('offline, unavailable connectivity and background time never consume retry attempts', async () => {
  const h = harness(); collect(h); await h.runtime.pump(); assert.equal(h.calls.reports.length, 0);
  h.runtime.foreground(true); h.behavior.online = false;
  for (let n = 0; n < 10; n++) await h.runtime.pump();
  h.behavior.networkError = true; h.behavior.online = true; await h.runtime.pump();
  assert.equal(h.runtime.model.state.pending, undefined); assert.equal(h.runtime.model.state.lastSlotAt, 0);
  h.behavior.networkError = false; await h.runtime.pump(); assert.equal(h.calls.reports.length, 1);
  assert.equal(h.saved().outcome, 'sent'); assert.equal(h.calls.order.at(-3), 'disk');
});

test('default product diagnostics report the stable environment rather than Dev', async () => {
  const h=harness(undefined,'default');collect(h);h.runtime.foreground(true);await h.runtime.pump();
  assert.equal(h.calls.reports[0].environment.product,'stable');
});

test('storage failure blocks the network and preserves the packet and budget for a safe retry', async () => {
  const h = harness(); collect(h); h.runtime.foreground(true); h.behavior.failWrites = true;
  await h.runtime.pump(); assert.equal(h.calls.reports.length, 0); assert.equal(h.runtime.model.state.pending, undefined);
  assert.equal(h.saved().lastSlotAt, 0); assert.match(h.storage.get('appDailyDiagnosticsStatus'), /不会自动发送/);
  h.behavior.failWrites = false; await h.runtime.pump(); assert.equal(h.calls.reports.length, 1); assert.equal(h.saved().outcome, 'sent');
});

test('concurrent foreground pumps send once and persist reservations before the network request', async () => {
  const h = harness(); collect(h); h.runtime.foreground(true); let finish;
  h.behavior.receive = () => new Promise(resolve => { finish = resolve; });
  const first = h.runtime.pump(); await Promise.resolve(); await Promise.resolve();
  await h.runtime.pump(); assert.equal(h.calls.reports.length, 1); assert.equal(h.saved().pending.attempts, 1);
  assert.deepEqual(h.calls.order.slice(-2), ['disk', 'network']); finish(); await first;
});

test('lost acknowledgements/restarts retry the same UUID; disabling clears data and never resets the daily slot', async () => {
  const h = harness(); collect(h); h.runtime.foreground(true);
  h.behavior.receive = async () => { h.behavior.failWrites = true; };
  await h.runtime.pump(); const original = h.calls.reports[0], disk = h.text();
  assert.equal(h.saved().pending.report.id, original.id); assert.equal(h.saved().pending.attempts, 1);
  const reopened = harness(disk); reopened.now(T + DAY + 5 * 60000); reopened.runtime.foreground(true); await reopened.runtime.pump();
  assert.deepEqual(reopened.calls.reports[0], original);
  reopened.runtime.setEnabled(false); assert.equal(reopened.saved().pending, undefined); assert.equal(reopened.saved().buckets.length, 0);
  const lastSlotAt = reopened.saved().lastSlotAt; reopened.runtime.setEnabled(true); assert.equal(reopened.saved().lastSlotAt, lastSlotAt);
});

test('consent withdrawal during transmission discards completion; failed opt-out stops this run even without disk access', async () => {
  const h = harness(); collect(h); h.runtime.foreground(true); let finish;
  h.behavior.receive = () => new Promise(resolve => { finish = resolve; }); const first = h.runtime.pump();
  await new Promise(setImmediate); assert.equal(h.calls.reports.length, 1); h.behavior.failWrites = true;
  assert.throws(() => h.runtime.setEnabled(false), /本次运行已停止/);
  assert.equal(h.storage.get('appDailyDiagnosticsEnabled'), false); assert.equal(h.runtime.model.state.pending, undefined);
  finish(); await first; assert.equal(h.runtime.model.state.outcome, ''); assert.equal(h.runtime.model.state.enabled, false);
  h.runtime.record('APP_PAGE_LOAD_FAILED'); assert.equal(h.runtime.model.state.buckets.length, 0);
});

test('malformed local files fail closed and remain byte-for-byte unchanged', async () => {
  for (const raw of ['', '{bad', 'null', '{}', 'true']) {
    const h = harness(raw); assert.throws(() => h.runtime.setEnabled(true), /原文件已保留/);
    h.runtime.foreground(true); await h.runtime.pump(); h.runtime.dispose();
    assert.equal(h.text(), raw); assert.equal(h.calls.writes.length, 0); assert.equal(h.calls.reports.length, 0);
  }
});

test('crash recovery reads only name/time, excludes pre-consent history and deduplicates system delivery', () => {
  const h = harness(); h.runtime.setEnabled(true); const watcher = h.calls.watchers[0]; h.now(T + DAY);
  const params = { time: T + 1 };
  for (const key of ['external_log', 'reason', 'process_name', 'trace']) Object.defineProperty(params, key, { get() { throw Error('sensitive access'); } });
  const event = { name: 'APP_CRASH', params };
  watcher.onReceive('OS', [{ appEventInfos: [event, event, { name: 'APP_FREEZE', params: { time: T - 1 } }] }]);
  assert.equal(h.saved().buckets[0].groups[0].count, 1); assert.equal(h.saved().buckets[0].groups[0].build, 'unknown');
  const reopened = harness(h.text()); reopened.now(T + DAY);
  reopened.calls.watchers[0].onReceive('OS', [{ appEventInfos: [event] }]);
  assert.equal(reopened.runtime.model.state.buckets[0].groups[0].count, 1);
});

test('curated polling aggregates sanitized failures once and excludes normal cancellation/sandbox decisions', () => {
  const h = harness(); h.runtime.setEnabled(true); const id = randomUUID();
  const state = { id: 'browser-use', message: 'token /private/path', failure: { id, stage: 'download-tools', code: 'PLUGIN_NETWORK_FAILED', occurredAt: T, platform: 'linux-x64' } };
  for (let n = 0; n < 100; n++) h.runtime.curated(state);
  for (const code of ['PLUGIN_INSTALL_INTERRUPTED', 'BROWSER_ROOT_SANDBOX', 'REVISION_CONFLICT']) h.runtime.curated({ ...state, failure: { ...state.failure, id: randomUUID(), code } });
  assert.equal(h.runtime.model.state.buckets[0].groups[0].count, 1); assert.equal(JSON.stringify(h.runtime.model.state).includes('/private'), false);
});
