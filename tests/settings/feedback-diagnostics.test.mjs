import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const path = 'entry/src/main/ets/features/settings/';
const catalog = loadEts('entry/src/main/ets/core/agent/AgentProviderCatalog.ets');
const diagnostics = loadEts(path + 'model/FeedbackDiagnostics.ets', { '../../../core/agent/AgentProviderCatalog': catalog });
const drafts = loadEts(path + 'model/FeedbackDraft.ets');
const contact = loadEts(path + 'model/FeedbackContact.ets', { './FeedbackDraft': drafts });
const copy = value => JSON.parse(JSON.stringify(value));

test('receipt storage bounds retained IDs and preserves unreadable files', () => {
  let saved, broken = false;
  const { FeedbackReceiptStore } = loadEts(path + 'service/FeedbackReceiptStore.ets', {
    '../../../core/storage/SettingsFile': {
      readSettingsFile: () => saved,
      writeSettingsFile: (_, value) => { if (broken) throw Error('disk full'); saved = value; }
    }
  });
  const context = { filesDir: '/app' }, store = new FeedbackReceiptStore(context);
  for (let index = 0; index < 205; index++) assert.equal(store.remember('task:message:' + index), true);
  const restored = new FeedbackReceiptStore(context);
  assert.equal(restored.keys().length, 200); assert.equal(restored.has('task:message:4'), false);
  assert.equal(restored.has('task:message:204'), true);
  assert.deepEqual(Object.keys(JSON.parse(saved)[0]).sort(), ['key', 'sentAt']);
  assert.equal(restored.remember('bad\nkey'), false);
  broken = true; assert.equal(restored.remember('task:message:failed-write'), false);
  assert.equal(restored.has('task:message:failed-write'), true);
  saved = '{corrupted'; broken = false;
  const unreadable = new FeedbackReceiptStore(context);
  assert.equal(unreadable.remember('task:message:new'), false); assert.equal(saved, '{corrupted');
});

test('successful feedback survives restart and equal errors in other turns have separate receipts', async () => {
  const h = harness();
  const send = (task, entry) => h.runtime.reportError(task, '手机 Agent', 'HTTP 503 service unavailable', true, '', '', task + ':message:' + entry);
  await send('source', 'one');
  h.runtime.dispose(); h.runtime.configure({ filesDir: '/app' });
  assert.deepEqual(copy(h.runtime.sentKeys()), ['source:message:one']);
  assert.match(await send('source', 'one'), /已反馈/); assert.equal(h.reports.length, 1);
  await send('source', 'two'); await send('other', 'one'); assert.equal(h.reports.length, 3);
  assert.equal(JSON.stringify([...h.files.values()]).includes('service unavailable'), false);
});

test('failed sending is retryable and receipt write failure never misreports HTTP success', async () => {
  const h = harness(), send = () => h.runtime.reportError('source', '手机 Agent', 'timeout', true, '', '', 'source:message:one');
  h.failSend(true); await assert.rejects(send(), /network failed/); assert.equal(h.runtime.sentKeys().length, 0);
  h.failSend(false); h.failReceipt(true); assert.match(await send(), /已提交.*未保存/);
  assert.deepEqual(copy(h.runtime.sentKeys()), ['source:message:one']);
  await send(); assert.equal(h.reports.length, 2, 'a successful send must not repeat after a local write failure');
});

test('connection feedback follows transport episodes independently of historical model errors', async () => {
  const h = harness(), notify = view => { for (const listener of h.remote) listener({ taskId: 'source', connected: false, ...view }); };
  notify({ error: 'connection timeout', connectionError: 'connection timeout' });
  const first = h.runtime.connectionKey('source', '远程 Agent', 'connection timeout');
  await h.runtime.reportError('source', '远程 Agent', 'older model error', true, '', '', 'source:message:old');
  assert.equal(h.runtime.connectionKey('source', '远程 Agent', 'connection timeout'), first);
  notify({ error: 'older model error', connectionError: '' });
  notify({ error: 'connection timeout', connectionError: 'connection timeout' });
  assert.notEqual(h.runtime.connectionKey('source', '远程 Agent', 'connection timeout'), first);
});

test('diagnostics retain a redacted error summary and public codes without response payloads or credentials', () => {
  const history = new diagnostics.FeedbackDiagnosticHistory();
  history.observe('private-task', '手机 Agent', 'HTTP status 401 https://user:password@example.org/private?key=sk-secret\nAuthorization: Bearer secret\n/private/a.txt prompt-content', 'SECRET_TOKEN', false, 1234);
  const result = history.recent();
  assert.deepEqual(copy(result), [{ occurredAt: 1234, source: '手机 Agent', category: '认证或权限', code: 'HTTP 401',
    summary: 'HTTP status 401 [地址已隐藏]', modelId: '', connected: false }]);
  for (const secret of ['private-task', 'password', 'example.org', 'sk-secret', 'Bearer', '/private', 'prompt-content', 'SECRET_TOKEN']) {
    assert.equal(JSON.stringify(result).includes(secret), false);
  }
  history.observe('other', '远程 Agent', 'timeout', 'TIMEOUT', true, 1250);
  assert.equal(history.recent('private-task').length, 1);
  assert.equal(history.recent('other')[0].category, '请求超时');
  assert.equal(diagnostics.feedbackErrorCode('HTTP 429 secret body', 'LOCAL_MODEL_ERROR'), 'LOCAL_MODEL_ERROR / HTTP 429');
});

test('provider JSON keeps the actual error message and leading HTTP status, excluding all other fields', () => {
  const raw = '503: ' + JSON.stringify({ message: '【演示】模拟模型连接失败，仅用于查看反馈按钮。',
    type: 'feedback_demo', code: 'private-provider-code', request: { messages: ['private-prompt'] }, headers: { authorization: 'private-key' } });
  assert.equal(diagnostics.feedbackErrorSummary(raw), '503: 【演示】模拟模型连接失败，仅用于查看反馈按钮。');
  assert.equal(diagnostics.feedbackErrorCode(raw, 'LOCAL_MODEL_ERROR'), 'LOCAL_MODEL_ERROR / HTTP 503');
  assert.equal(diagnostics.feedbackErrorSummary('HTTP 400: {"error":{"message":"Unknown model","body":"private-body"}}'), 'HTTP 400: Unknown model');
  assert.equal(diagnostics.feedbackErrorSummary('HTTP 500: {"request":"private-content"'), 'HTTP 500: 服务返回的详细内容已省略');
});

test('error summaries redact secrets, addresses, files, request text and stack frames before retention', () => {
  const cases = [
    ['API key=secret-value Authorization: Bearer token-value', ['secret-value', 'token-value']],
    ['API_KEY="quoted-secret" password=hidden-password token=other-token', ['quoted-secret', 'hidden-password', 'other-token']],
    ['Rejected sk-demo-secret gsk_demo-secret hf_demo-secret', ['sk-demo-secret', 'gsk_demo-secret', 'hf_demo-secret']],
    ['Connect https://user:pass@example.org/private?key=sensitive at 192.168.1.20:8000 or [fe80::12:34]', ['user:pass', 'example.org', 'sensitive', '192.168', 'fe80']],
    ['Cannot open "/Users/person/My Project/private.txt" or C:\\Users\\person\\key.pem; contact person@example.org', ['person', 'private.txt', 'key.pem', 'example.org']],
    ['Invalid prompt: this is a private user message', ['private user message']],
    ['Model failed\n    at internal (/private/stack.js:14)\nAuthorization: secret', ['internal', '/private', 'secret']],
    ['Bad token ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890', ['ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890']],
    ['-----BEGIN PRIVATE KEY-----\nprivate-key-material\n-----END PRIVATE KEY-----', ['PRIVATE KEY', 'private-key-material']]
  ];
  for (const [raw, secrets] of cases) {
    const summary = diagnostics.feedbackErrorSummary(raw);
    assert.ok(summary.length > 0 && summary.length <= 500);
    for (const secret of secrets) assert.equal(summary.includes(secret), false, `${secret} remained in ${summary}`);
  }
});

test('error history is bounded, survives a cleared error and does not duplicate repeated publications', () => {
  const history = new diagnostics.FeedbackDiagnosticHistory();
  history.observe('task', '手机 Agent', 'timeout', '', true, 1);
  history.observe('task', '手机 Agent', 'timeout', '', true, 2);
  history.observe('task', '手机 Agent', '', '', true, 3);
  assert.equal(history.recent().length, 1);
  history.observe('task', '手机 Agent', 'timeout', '', false, 4);
  assert.equal(history.recent().length, 2);
  for (let i = 0; i < 30; i++) history.observe('t' + i, '手机 Agent', 'failure', '', true, i + 5);
  assert.equal(history.recent().length, 5);
  assert.equal(history.recent('task').length, 0);
  const exposed = history.recent(); exposed[0].category = 'modified';
  assert.notEqual(history.recent()[0].category, 'modified');
});

test('clicking a known failure does not duplicate it or discard its native code and model', () => {
  const history = new diagnostics.FeedbackDiagnosticHistory();
  const error = '503: {"message":"model unavailable"}';
  history.observe('task', '手机 Agent', error, 'LOCAL_MODEL_ERROR', true, 1, 'mimo-v2.6-pro');
  history.observe('task', '手机 Agent', error, '', true, 2);
  assert.equal(history.recent().length, 1);
  assert.equal(history.recent()[0].code, 'LOCAL_MODEL_ERROR / HTTP 503');
  assert.equal(history.recent()[0].modelId, 'mimo-v2.6-pro');
  history.observe('task', '手机 Agent', '503: {"message":"different failure"}', 'LOCAL_MODEL_ERROR', true, 3);
  assert.equal(history.recent().length, 2, 'different errors in the same category must remain distinguishable');
  history.observe('other', '远程 Agent', 'timeout', '', false, 4, 'https://private-model-host/path');
  assert.equal(history.recent('other')[0].modelId, '', 'only models from the public catalog are retained');
});

function harness(initial = drafts.emptyFeedbackDraft()) {
  let saved = copy(initial), fail = false, receiptFailure = false, sendFailure = false;
  const local = new Set(), remote = new Set(), appStorage = new Map(), reports = [];
  const files = new Map();
  const receipts = loadEts(path + 'service/FeedbackReceiptStore.ets', {
    '../../../core/storage/SettingsFile': {
      readSettingsFile: key => files.get(key),
      writeSettingsFile: (key, value) => { if (receiptFailure) throw Error('disk full'); files.set(key, value); }
    }
  });
  const versions = { appVersion: '1.0.0', appBuild: '1000000', mobilePiDurable: '1.0.2', remoteRuntime: '0.1.27' };
  const manager = listeners => ({ subscribe: fn => listeners.add(fn), unsubscribe: fn => listeners.delete(fn) });
  const { FeedbackRuntime: runtime } = loadEts(path + 'service/FeedbackRuntime.ets', {
    '@kit.BasicServicesKit': { deviceInfo: { osFullName: 'HarmonyOS test', sdkApiVersion: 26, deviceType: 'phone' } },
    '../../../core/agent/AgentRuntime': { AgentRuntime: { manager: () => manager(remote) } },
    '../../../core/agent/local/LocalAgentRuntime': { LocalAgentRuntime: { manager: () => manager(local) } },
    '../model/BuildVersions': { BuildVersions: versions },
    '../model/FeedbackDiagnostics': diagnostics,
    './FeedbackReceiptStore': receipts,
    './FeedbackReporter': { FeedbackReporter: class {
      async submit(...args) { reports.push(copy(args)); if (sendFailure) throw Error('network failed'); return '诊断信息已提交'; }
      dispose() {}
    } },
    './FeedbackDraftStore': { FeedbackDraftStore: class {
      load() { return copy(saved); }
      save(value) { if (fail) throw Error('disk full'); assert.equal(drafts.validFeedbackDraft(value), true); saved = copy(value); }
    } }
  }, { AppStorage: { get: key => appStorage.get(key), setOrCreate: (key, value) => appStorage.set(key, value) } });
  runtime.configure({ filesDir: '/app' });
  return { runtime, local, remote, appStorage, reports, files, saved: () => saved, fail: value => { fail = value; },
    failReceipt: value => { receiptFailure = value; }, failSend: value => { sendFailure = value; } };
}

test('chat preparation includes diagnostics and preserves an existing mail draft without sending', () => {
  const initial = { ...drafts.emptyFeedbackDraft(), kind: 'complaint', message: 'existing text', contact: 'reply@example.org',
    images: [{ id: '12345678-1234-1234-1234-123456789012', name: 'chosen.png', size: 12, extension: 'png' }] };
  const h = harness(initial);
  for (const listener of h.local) listener({ taskId: 'source', error: 'HTTP 429 private response', connected: true });
  for (const listener of h.local) listener({ taskId: 'source', error: '', connected: true });
  h.runtime.prepare('please report this', 'source', true);
  const saved = h.saved();
  assert.equal(saved.kind, initial.kind); assert.deepEqual(saved.images, initial.images); assert.equal(saved.contact, initial.contact);
  assert.equal(saved.message, 'existing text\n\nplease report this');
  assert.match(saved.diagnostics, /HTTP 429/); assert.match(saved.diagnostics, /1\.0\.2/);
  assert.match(saved.diagnostics, /错误摘要：HTTP 429 private response/);
  assert.equal(h.appStorage.get('feedbackOpenRequest'), 1);
  h.runtime.prepare('please report this', 'source'); assert.equal(h.saved().message, saved.message);
  const mail = contact.feedbackMail(h.saved(), '1.0.0'); assert.ok(mail.body.includes(h.saved().diagnostics));
  const removed = { ...h.saved(), diagnostics: undefined };
  assert.equal(contact.feedbackMail(removed, '1.0.0').body.includes('HTTP 429'), false);
  h.runtime.dispose(); assert.equal(h.local.size, 0); assert.equal(h.remote.size, 0);
});

test('one-click feedback sends sanitized errors without editing or opening the manual mail draft', async () => {
  const initial = { ...drafts.emptyFeedbackDraft(), kind: 'feature', message: 'previous draft', contact: 'reply@example.org',
    images: [{ id: '12345678-1234-1234-1234-123456789012', name: 'chosen.png', size: 12, extension: 'png' }] };
  const h = harness(initial);
  const message = '503: {"message":"【演示】模拟模型连接失败，仅用于查看反馈按钮。","debug":"private-response"}';
  for (const listener of h.local) listener({ taskId: 'source', error: message, connected: true, modelId: 'mimo-v2.6-pro',
    snapshot: { lastError: { code: 'LOCAL_MODEL_ERROR', message } } });
  await h.runtime.reportError('source', '手机 Agent', message, true, '', '', 'source:message:entry');
  assert.deepEqual(h.saved(), initial);
  const [identity, incident, report] = h.reports[0];
  assert.match(incident.summary, /^503: 【演示】模拟模型连接失败/);
  assert.equal(incident.code, 'LOCAL_MODEL_ERROR / HTTP 503');
  assert.match(report, /模型：mimo-v2.6-pro/); assert.equal(report.split('记录时间：').length, 2);
  for (const privateValue of ['private-response', initial.message, initial.contact, initial.images[0].name]) {
    assert.equal(JSON.stringify([incident, report]).includes(privateValue), false);
  }
  await h.runtime.reportError('source', '手机 Agent', message, true, '', '', 'source:message:entry');
  assert.equal(identity, 'source:message:entry');
  assert.equal(h.reports.length, 1, 'sent incidents must not be transmitted again');
  assert.deepEqual(h.saved(), initial); assert.equal(h.appStorage.size, 0);
});

test('reporting remains independent of a full manual draft, an active editor and local save failures', async () => {
  const h = harness({ ...drafts.emptyFeedbackDraft(), message: 'x'.repeat(2000) });
  h.runtime.editorActive(true); h.fail(true);
  await h.runtime.reportError('source', '远程 Agent', 'HTTP 503 temporarily unavailable', false, '', '', 'source:message:entry');
  assert.equal(h.saved().message, 'x'.repeat(2000));
  assert.equal(h.saved().diagnostics, undefined);
  assert.match(h.reports[0][2], /错误摘要：HTTP 503 temporarily unavailable/);
});

test('active form, full draft, and failed save cannot be overwritten by a chat feedback request', () => {
  const h = harness({ ...drafts.emptyFeedbackDraft(), message: 'preserve me' });
  h.runtime.editorActive(true); assert.throws(() => h.runtime.prepare('addition', 'source', true), /反馈页已打开/);
  assert.equal(h.saved().message, 'preserve me'); assert.equal(h.appStorage.size, 0);
  h.runtime.editorActive(false); h.fail(true);
  assert.throws(() => h.runtime.prepare('addition', 'source', true), /disk full/);
  assert.equal(h.saved().message, 'preserve me'); assert.equal(h.appStorage.size, 0);
  const full = harness({ ...drafts.emptyFeedbackDraft(), message: 'x'.repeat(1999) });
  assert.throws(() => full.runtime.prepare('addition'), /字数上限/); assert.equal(full.saved().message.length, 1999);
});

test('a new connection error cannot inherit an older model failure code', () => {
  const h = harness();
  for (const listener of h.remote) listener({ taskId: 'source', error: 'connection timeout', connected: false,
    snapshot: { lastError: { code: 'AUTH_FAILED', message: 'previous authentication error' } } });
  const report = h.runtime.diagnostics('source');
  assert.match(report, /请求超时/); assert.equal(report.includes('AUTH_FAILED'), false);
});
