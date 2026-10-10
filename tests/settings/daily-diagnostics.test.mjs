import assert from 'node:assert/strict';
import { test } from 'node:test';
import { randomUUID } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
const model = loadEts('entry/src/main/ets/features/settings/model/DailyDiagnostics.ets');
const { DailyDiagnostics, DIAGNOSTIC_DAY_MS: DAY, validDailyDiagnostics } = model;
const T = Date.parse('2026-10-10T12:00:00Z');
const fault = { module: 'browser-use', stage: 'download-tools', code: 'PLUGIN_NETWORK_FAILED', platform: 'linux-x64', build: 'a'.repeat(64) };
const env = { version: '1.0.0', buildNumber: '1000000', sourceBuild: 'a'.repeat(64), product: 'dev', sdkApi: 26 };
const copy = value => JSON.parse(JSON.stringify(value));
function enabled() { const value = new DailyDiagnostics(); value.setEnabled(true, T); return value; }

test('disabled collection is inert and consent excludes older, malformed, sensitive and session data', () => {
  const value = new DailyDiagnostics(); const before = copy(value.state);
  assert.equal(value.capture(fault, T, T), false); assert.equal(value.beginAttempt(T + DAY, randomUUID(), env), undefined);
  assert.deepEqual(copy(value.state), before); value.setEnabled(true, T);
  for (const invalid of [{ ...fault, code: 'LOCAL_MODEL_ERROR' }, { ...fault, module: 'chat' }, { ...fault, stage: '/secret' },
    { ...fault, platform: 'private-host.example' }, { ...fault, build: 'token' }]) assert.equal(value.capture(invalid, T, T), false);
  assert.equal(value.capture(fault, T - 1, T), false); assert.equal(value.capture(fault, T + 60001, T), false);
  value.capture({ ...fault, message: 'private', stack: '/secret', hostname: 'private' }, T + 1, T + 1);
  assert.equal(JSON.stringify(value.state).includes('private'), false); assert.equal(JSON.stringify(value.state).includes('/secret'), false);
  assert.equal(validDailyDiagnostics(value.state), true);
});

test('repeated faults aggregate while stable plugin failure IDs are not recounted by status polling or restart', () => {
  const value = enabled(), id = randomUUID();
  for (let n = 0; n < 100; n++) value.capture(fault, T + n, T + n);
  assert.equal(value.state.buckets[0].groups[0].count, 100);
  assert.equal(value.capture(fault, T + 100, T + 100, id), true);
  const reopened = new DailyDiagnostics(copy(value.state));
  assert.equal(reopened.capture(fault, T + 100, T + 200, id), false);
  assert.equal(reopened.state.buckets[0].groups[0].count, 101);
});

test('today is never uploaded and next-day retries preserve one logical report and an immutable packet', () => {
  const value = enabled(); value.capture(fault, T + 1, T + 1);
  assert.equal(value.beginAttempt(T + 2, randomUUID(), env), undefined);
  const id = randomUUID(), first = copy(value.beginAttempt(T + DAY, id, env));
  assert.equal(first.bucket.day, '2026-10-10'); assert.equal(value.state.lastSlotDay, '2026-10-11');
  value.capture({ ...fault, code: 'PLUGIN_STORAGE_FULL' }, T + DAY + 1, T + DAY + 1);
  assert.equal(value.beginAttempt(T + DAY + 1, randomUUID(), env), undefined);
  value.complete(id, false, T + DAY + 2);
  const reopened = new DailyDiagnostics(copy(value.state));
  assert.deepEqual(copy(reopened.beginAttempt(T + DAY + 5 * 60000, randomUUID(), { ...env, version: '2.0.0' })), first);
  reopened.complete(id, true, T + DAY + 5 * 60000);
  assert.equal(reopened.beginAttempt(T + DAY + 6 * 60000, randomUUID(), env), undefined);
  assert.equal(reopened.state.outcome, 'sent'); assert.equal(reopened.state.buckets.length, 1);
});

test('switching consent, time zones, restarts and rolling back the clock cannot create another daily report', () => {
  const value = enabled(); value.capture(fault, T + 1, T + 1);
  const first = value.beginAttempt(T + DAY, randomUUID(), env); value.complete(first.id, true, T + DAY);
  value.setEnabled(false, T + DAY + 1); assert.equal(value.state.buckets.length, 0); assert.equal(value.state.seen.length, 0);
  value.setEnabled(true, T + DAY + 2); value.capture(fault, T + DAY + 3, T + DAY + 3);
  const restarted = new DailyDiagnostics(copy(value.state));
  assert.equal(restarted.beginAttempt(T + DAY - 1, randomUUID(), env), undefined);
  assert.equal(restarted.beginAttempt(T + DAY + 13 * 3600000, randomUUID(), env), undefined, 'UTC midnight is not a fresh rolling budget');
  assert.ok(restarted.beginAttempt(T + 2 * DAY, randomUUID(), env));
});

test('an upload finishing across UTC midnight reserves its completion day too', () => {
  const value = enabled(); value.capture(fault, T + 1, T + 1);
  const start = Date.parse('2026-10-11T23:59:59Z'), first = value.beginAttempt(start, randomUUID(), env);
  value.capture(fault, T + DAY + 1, T + DAY + 1);
  const finish = start + 2000; value.complete(first.id, true, finish);
  assert.equal(value.beginAttempt(start + DAY + 1, randomUUID(), env), undefined);
  assert.equal(value.state.lastSlotDay, '2026-10-12');
});

test('retries exhaust after three attempts without creating a new report that day', () => {
  const value = enabled(); value.capture(fault, T + 1, T + 1);
  const first = value.beginAttempt(T + DAY, randomUUID(), env);
  value.complete(first.id, false, T + DAY);
  assert.equal(value.beginAttempt(T + DAY + 100, randomUUID(), env), undefined);
  assert.equal(value.beginAttempt(T + DAY + 5 * 60000, randomUUID(), env).id, first.id);
  value.complete(first.id, false, T + DAY + 5 * 60000);
  assert.equal(value.beginAttempt(T + DAY + 35 * 60000, randomUUID(), env).id, first.id);
  value.complete(first.id, false, T + DAY + 35 * 60000);
  assert.equal(value.state.pending, undefined); assert.equal(value.state.outcome, 'failed');
  assert.equal(value.beginAttempt(T + DAY + 36 * 60000, randomUUID(), env), undefined);
});

test('an offline backlog drains at most one report per day, never as a startup burst', () => {
  const value = enabled();
  for (let n = 0; n < 7; n++) value.capture(fault, T + n * DAY, T + n * DAY);
  const first = value.beginAttempt(T + 7 * DAY, randomUUID(), env); value.complete(first.id, true, T + 7 * DAY);
  assert.equal(first.bucket.day, '2026-10-10'); assert.equal(value.state.buckets.length, 6);
  for (let n = 1; n < 100; n++) assert.equal(value.beginAttempt(T + 7 * DAY + n, randomUUID(), env), undefined);
  const second = value.beginAttempt(T + 8 * DAY, randomUUID(), env); assert.equal(second.bucket.day, '2026-10-11');
});

test('a crash after reserving the final attempt cannot retry it or block newer reports indefinitely', () => {
  const value = enabled(); value.capture(fault, T, T);
  const first = value.beginAttempt(T + DAY, randomUUID(), env); value.complete(first.id, false, T + DAY);
  value.beginAttempt(T + DAY + 5 * 60000, randomUUID(), env); value.complete(first.id, false, T + DAY + 5 * 60000);
  value.beginAttempt(T + DAY + 35 * 60000, randomUUID(), env);
  const restarted = new DailyDiagnostics(copy(value.state));
  assert.equal(restarted.beginAttempt(T + DAY + 65 * 60000, randomUUID(), env), undefined);
  assert.equal(restarted.state.pending, undefined); assert.equal(restarted.state.lastSlotDay, '2026-10-11');
  restarted.capture(fault, T + DAY + 66 * 60000, T + DAY + 66 * 60000);
  assert.ok(restarted.beginAttempt(T + 2 * DAY, randomUUID(), env));
});

test('historical crash metadata never changes a frozen report and old data expires within seven days', () => {
  const value = enabled(); value.capture(fault, T + 1, T + 1);
  const first = copy(value.beginAttempt(T + DAY, randomUUID(), env));
  value.capture({ module: 'app', stage: 'runtime', code: 'APP_CRASH', platform: 'phone', build: 'unknown' }, T + 2, T + DAY + 2);
  assert.deepEqual(copy(value.state.pending.report), first);
  assert.equal(value.state.buckets[0].day, '2026-10-11');
  value.prune(T + 10 * DAY); assert.equal(value.state.buckets.length, 0); assert.equal(value.state.pending, undefined);
});

test('fault group, receipt and file size bounds hold under thousands of different failures', () => {
  const value = enabled();
  for (let n = 0; n < 2000; n++) value.capture({ ...fault, build: n.toString(16).padStart(64, '0') }, T + n, T + n, randomUUID());
  assert.equal(value.state.buckets[0].groups.length, 20); assert.equal(value.state.buckets[0].omitted, 1980);
  assert.equal(value.state.seen.length, 512); assert.ok(JSON.stringify(value.state).length < 131072);
  assert.equal(validDailyDiagnostics(value.state), true);
});

test('day storage stays bounded during clock changes and accepted minute-level remote clock skew', () => {
  const value = enabled();
  for (let n = 0; n < 8; n++) value.capture(fault, T + n * DAY, T + n * DAY);
  const midnight = Date.parse('2026-10-17T23:59:59Z'); value.capture(fault, midnight + 2000, midnight);
  assert.equal(value.state.buckets.length, 8); assert.equal(validDailyDiagnostics(value.state), true);
  value.capture(fault, T + 100 * DAY, T + 100 * DAY);
  for (let n = 1; n < 9; n++) value.capture(fault, T + n * DAY, T + n * DAY);
  assert.ok(value.state.buckets.length <= 8); assert.equal(validDailyDiagnostics(value.state), true);
});

test('corrupt persisted state is rejected rather than resetting consent or the delivery budget', () => {
  for (const invalid of [null, {}, { ...copy(enabled().state), buckets: [{ day: '2026-99-99', groups: [fault], omitted: 0 }] },
    { ...copy(enabled().state), lastSlotDay: '2026-99-99' }, { ...copy(enabled().state), lastSuccessAt: -1 }]) {
    if (invalid === null) { assert.equal(validDailyDiagnostics(invalid), false); continue; }
    assert.throws(() => new DailyDiagnostics(invalid));
  }
});
