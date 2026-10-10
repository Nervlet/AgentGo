import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const path = 'entry/src/main/ets/features/settings/';
const incident = { occurredAt: 1791024900000, source: '手机 Agent', category: '网络或连接',
  code: 'LOCAL_MODEL_ERROR / HTTP 503', summary: 'HTTP 503 连接失败', modelId: 'mimo-v2.6-pro', connected: true };

function harness() {
  const config = { posthogHost: 'https://eu.i.posthog.com', posthogProjectToken: 'phc_test_public_project' };
  const calls = [], sessions = [];
  const behavior = { status: 200, body: '{"status":1}', beforeResponse: async () => {} };
  class Request { constructor(url, method, headers, body, _a, _b, options) { Object.assign(this, { url, method, headers, body, options }); } }
  const { FeedbackReporter } = loadEts(path + 'service/FeedbackReporter.ets', {
    '@kit.RemoteCommunicationKit': { rcp: { Request, createSession() {
      const session = { cancelled: false, closed: false,
        cancel() { this.cancelled = true; }, close() { this.closed = true; },
        async fetch(request) {
          calls.push(request); await behavior.beforeResponse();
          if (behavior.error) throw behavior.error;
          const bytes = new TextEncoder().encode(behavior.body);
          for (let offset = 0; offset < bytes.length; offset += 17) {
            request.options.tracing.httpEventsHandler.onDataReceive(bytes.slice(offset, offset + 17).buffer);
          }
          return { statusCode: behavior.status };
        }
      };
      sessions.push(session); return session;
    } } },
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID, TextDecoder: class {
      constructor(encoding, options) { this.decoder = new TextDecoder(encoding, options); }
      decodeToString(bytes) { return this.decoder.decode(bytes); }
    } } },
    '@kit.BasicServicesKit': { deviceInfo: { osFullName: 'HarmonyOS test', sdkApiVersion: 26, deviceType: 'phone' } },
    '../model/BuildVersions': { BuildVersions: { appVersion: '1.0.0', appBuild: '1000000', mobilePiDurable: '1.0.2', remoteRuntime: '0.1.27' } },
    '../model/FeedbackConfig': { FeedbackConfig: config },
    '../model/DailyDiagnostics': loadEts(path + 'model/DailyDiagnostics.ets')
  });
  return { reporter: new FeedbackReporter(), calls, sessions, config, behavior };
}

test('one explicit report sends a personless exception to EU with bounded diagnostics and no local task identity', async () => {
  const h = harness(); assert.equal(h.calls.length, 0);
  assert.match(await h.reporter.submit('private-task-id', incident, '诊断内容'.repeat(2000)), /已提交/);
  const request = h.calls[0], event = JSON.parse(request.body);
  assert.equal(request.url, 'https://eu.i.posthog.com/i/v0/e/'); assert.equal(request.method, 'POST');
  assert.equal(event.event, '$exception'); assert.equal(event.api_key, h.config.posthogProjectToken);
  assert.equal(event.distinct_id, event.uuid); assert.match(event.uuid, /^[0-9a-f-]{36}$/);
  assert.equal(event.timestamp, new Date(incident.occurredAt).toISOString());
  assert.deepEqual(event.properties.$exception_list[0], { type: incident.code, value: incident.summary,
    mechanism: { type: 'agentgo.user_feedback', handled: true, synthetic: true } });
  assert.equal(event.properties.$process_person_profile, false); assert.equal(event.properties.$geoip_disable, true);
  assert.equal(event.properties.$ip, '0.0.0.0'); assert.equal(event.properties.diagnostics.length, 6000);
  assert.equal(event.properties.model, incident.modelId); assert.equal(event.properties.app_version, '1.0.0');
  assert.equal(request.body.includes('private-task-id'), false); assert.deepEqual(Object.keys(request.headers).sort(), ['Accept', 'Content-Type']);
  assert.equal(request.options.transfer.autoRedirect, false); assert.equal(request.options.tracing.verbose, false);
  assert.equal(h.sessions[0].closed, true);
});

test('repeated pending and completed clicks send once, and a different report gets a fresh anonymous ID', async () => {
  const h = harness(); let finish;
  h.behavior.beforeResponse = () => new Promise(resolve => { finish = resolve; });
  const first = h.reporter.submit('same', incident, 'diagnostics');
  assert.equal(h.reporter.submit('same', incident, 'new snapshot'), first);
  await assert.rejects(h.reporter.submit('other', incident, ''), /正在反馈/);
  assert.equal(h.calls.length, 1); finish(); await first;
  assert.match(await h.reporter.submit('same', incident, ''), /已反馈/); assert.equal(h.calls.length, 1);
  h.behavior.beforeResponse = async () => {};
  await h.reporter.submit('other', incident, '');
  assert.notEqual(JSON.parse(h.calls[0].body).distinct_id, JSON.parse(h.calls[1].body).distinct_id);
});

test('a failed transmission can retry the exact event without changing its UUID or original timestamp', async () => {
  const h = harness(); h.behavior.error = Error('network includes private proxy details');
  await assert.rejects(h.reporter.submit('same', incident, 'original'), error => /请重试/.test(error.message) && !error.message.includes('private'));
  assert.equal(h.sessions[0].closed, true);
  h.behavior.error = undefined;
  await h.reporter.submit('same', { ...incident, occurredAt: Date.now() }, 'changed');
  assert.equal(h.calls[0].body, h.calls[1].body); assert.equal(h.sessions[1].closed, true);
});

test('redirects, HTTP errors, quota limits and malformed success responses are never reported as submitted', async () => {
  for (const [status, body] of [[302, '{"status":1}'], [400, '{"status":1}'], [401, '{}'], [429, '{}'], [500, '{}'],
    [200, '{"status":1,"quota_limited":["errors"]}'], [200, '{"status":1,"quota_limited":true}'],
    [200, '{"status":1,"error":"private detail"}'], [200, '<html>portal login</html>'], [200, 'null'], [200, '{}']]) {
    const h = harness(); Object.assign(h.behavior, { status, body });
    await assert.rejects(h.reporter.submit('test', incident, ''), /反馈未能发送/);
    assert.equal(h.sessions[0].closed, true);
  }
  const accepted = harness(); accepted.behavior.body = '{"status":"Ok","quota_limited":[]}';
  assert.match(await accepted.reporter.submit('test', incident, ''), /已提交/);
});

test('oversized replies and application disposal cancel the request and release its resources', async () => {
  const large = harness(); large.behavior.body = 'x'.repeat(9000);
  await assert.rejects(large.reporter.submit('test', incident, ''), /反馈未能发送/);
  assert.equal(large.sessions[0].cancelled, true); assert.equal(large.sessions[0].closed, true);
  const h = harness(); let finish;
  h.behavior.beforeResponse = () => new Promise(resolve => { finish = resolve; });
  const pending = h.reporter.submit('test', incident, ''); h.reporter.dispose(); finish();
  await assert.rejects(pending, /反馈未能发送/);
  assert.equal(h.sessions[0].cancelled, true); assert.equal(h.sessions[0].closed, true);
  await assert.rejects(h.reporter.submit('test', incident, ''), /尚未就绪/); assert.equal(h.calls.length, 1);
});

function dailyReport() {
  return { id: randomUUID(), createdAt: Date.parse('2026-10-11T12:00:00Z'), bucket: { day: '2026-10-10', omitted: 0,
    groups: [{ module: 'browser-use', stage: 'download-tools', code: 'PLUGIN_NETWORK_FAILED', platform: 'linux-x64',
      build: 'a'.repeat(64), count: 15000, firstSeen: Date.parse('2026-10-10T12:00:00Z'), lastSeen: Date.parse('2026-10-10T13:00:00Z') }] },
    environment: { version: '1.0.0', buildNumber: '1000000', sourceBuild: 'a'.repeat(64), product: 'dev', sdkApi: 26 } };
}

test('daily diagnostics send one custom event, only closed technical fields and no exception, user or installation identity', async () => {
  const h = harness(), report = dailyReport();
  report.secret = 'private'; report.bucket.groups[0].message = 'private conversation'; report.environment.hostname = 'private host';
  await h.reporter.submitDaily(report); const event = JSON.parse(h.calls[0].body);
  assert.equal(event.event, 'agentgo_daily_diagnostics'); assert.equal(event.uuid, report.id); assert.equal(event.distinct_id, report.id);
  assert.equal(event.properties.$process_person_profile, false); assert.equal(event.properties.$geoip_disable, true); assert.equal(event.properties.$ip, '0.0.0.0');
  assert.equal(event.properties.error_groups.length, 1); assert.equal(event.properties.error_groups[0].count, 15000);
  assert.equal(event.properties.$exception_list, undefined); assert.equal(event.properties.report_day, '2026-10-10');
  assert.equal(h.calls[0].body.includes('private'), false); assert.ok(h.calls[0].body.length < 32768);
});

test('automatic retries preserve the exact HTTP event and manual reports use a separate exception event', async () => {
  const h = harness(), report = dailyReport(); h.behavior.error = Error('private network details');
  await assert.rejects(h.reporter.submitDaily(report)); h.behavior.error = undefined; await h.reporter.submitDaily(report);
  assert.equal(h.calls[0].body, h.calls[1].body);
  await h.reporter.submit('manual', incident, 'chosen diagnostic');
  assert.equal(JSON.parse(h.calls[2].body).event, '$exception'); assert.notEqual(JSON.parse(h.calls[2].body).uuid, report.id);
});

test('invalid automatic records, wrong endpoints and unavailable configuration never send; quotas are not success', async () => {
  const h = harness(), report = dailyReport(); report.bucket.groups[0].code = 'LOCAL_MODEL_ERROR';
  await assert.rejects(h.reporter.submitDaily(report), /记录无效/); assert.equal(h.calls.length, 0);
  const off = harness(); off.config.posthogProjectToken = ''; await assert.rejects(off.reporter.submitDaily(dailyReport())); assert.equal(off.calls.length, 0);
  const wrong = harness(); wrong.config.posthogHost = 'https://private.example'; await assert.rejects(wrong.reporter.submitDaily(dailyReport())); assert.equal(wrong.calls.length, 0);
  const quota = harness(); quota.behavior.body = '{"status":1,"quota_limited":["events"]}';
  await assert.rejects(quota.reporter.submitDaily(dailyReport())); assert.equal(quota.sessions[0].closed, true);
});

test('missing or private API keys and an unexpected destination cannot trigger transmission', async () => {
  for (const token of ['', 'phx_private_key', 'phc_']) {
    const h = harness(); h.config.posthogProjectToken = token;
    await assert.rejects(h.reporter.submit('test', incident, ''), /一键反馈暂不可用/); assert.equal(h.calls.length, 0);
  }
  const h = harness(); h.config.posthogHost = 'https://unexpected.example';
  await assert.rejects(h.reporter.submit('test', incident, ''), /一键反馈暂不可用/); assert.equal(h.calls.length, 0);
});
