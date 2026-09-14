/*
 * Run: node --test tests/chat/voice-input.test.cjs
 * Uses TypeScript from project dependencies or the installed DevEco SDK.
 * For another SDK location set NERVLET_TYPESCRIPT_PATH to its TypeScript module.
 * The system permission and recognizer APIs are mocked; no microphone is accessed.
 */
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');

function loadTypeScript() {
  const candidates = [
    process.env.NERVLET_TYPESCRIPT_PATH,
    'typescript',
    '/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'
  ].filter(Boolean);
  for (const candidate of candidates) {
    try {
      return require(candidate);
    } catch (error) {
      if (error.code !== 'MODULE_NOT_FOUND') throw error;
    }
  }
  throw new Error('TypeScript is required. Set NERVLET_TYPESCRIPT_PATH to the DevEco SDK TypeScript module.');
}

const ts = loadTypeScript();
const servicePath = path.resolve(__dirname, '../../entry/src/main/ets/features/chat/service/VoiceInputService.ets');
const source = fs.readFileSync(servicePath, 'utf8').replace(/^import .*;\n/gm, '');
const compiled = ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2021, module: ts.ModuleKind.CommonJS },
  reportDiagnostics: true
});
assert.equal(compiled.diagnostics.length, 0, 'Voice service should transpile without syntax diagnostics.');

function deferred() {
  let resolve;
  const promise = new Promise((done) => { resolve = done; });
  return { promise, resolve };
}

function harness(options = {}) {
  let requests = 0;
  let creations = 0;
  let nextTimer = 1;
  const timers = new Map();
  const texts = [];
  const statuses = [];
  const engine = {
    listener: undefined,
    params: undefined,
    started: 0,
    finished: 0,
    cancelled: 0,
    shutdowns: 0,
    setListener(listener) { this.listener = listener; },
    startListening(params) { this.params = params; this.started += 1; },
    finish() { this.finished += 1; },
    cancel() { this.cancelled += 1; },
    shutdown() { this.shutdowns += 1; }
  };
  const sandbox = {
    exports: {},
    canIUse: () => options.supported !== false,
    abilityAccessCtrl: {
      GrantStatus: { PERMISSION_GRANTED: 0 },
      createAtManager: () => ({
        requestPermissionsFromUser: async (_context, permissions) => {
          requests += 1;
          assert.equal(permissions.join(','), 'ohos.permission.MICROPHONE');
          return options.permissionPromise ? await options.permissionPromise :
            { authResults: [options.denied ? -1 : 0] };
        }
      })
    },
    speechRecognizer: {
      createEngine: async (params) => {
        creations += 1;
        // SDK CreateEngineParams: online=1 selects the offline model.
        assert.equal(params.online, 1);
        return options.enginePromise ? await options.enginePromise : engine;
      }
    },
    setTimeout(callback, duration) {
      const id = nextTimer++;
      timers.set(id, { callback, duration });
      return id;
    },
    clearTimeout(id) { timers.delete(id); }
  };
  vm.runInNewContext(compiled.outputText, sandbox, { filename: servicePath });
  const service = new sandbox.exports.VoiceInputService({});
  return {
    service, engine, texts, statuses, timers,
    start: () => service.start((text) => texts.push(text), (status) => statuses.push(status)),
    requests: () => requests,
    creations: () => creations
  };
}

test('construction does not request microphone access; unsupported devices do not prompt', async () => {
  const h = harness({ supported: false });
  assert.equal(h.requests(), 0);
  await assert.rejects(h.start(), /不支持/);
  assert.equal(h.requests(), 0);
  assert.equal(h.creations(), 0);
});

test('denied microphone permission rejects before creating the recognizer', async () => {
  const h = harness({ denied: true });
  await assert.rejects(h.start(), /未获得麦克风权限/);
  assert.equal(h.creations(), 0);
  assert.match(h.statuses.at(-1), /^识别失败：/);
});

test('finish awaits final text, delivers it once, and releases the engine', async () => {
  const h = harness();
  await h.start();
  const id = h.engine.params.sessionId;
  h.engine.listener.onStart(id, '');
  h.engine.listener.onResult(id, { isFinal: false, isLast: false, result: '临时结果' });
  assert.equal(h.texts.length, 0);
  const done = h.service.finish();
  assert.equal(h.engine.finished, 1);
  assert.equal(h.engine.shutdowns, 0);
  h.engine.listener.onResult(id, { isFinal: true, isLast: true, result: '请检查登录问题' });
  await done;
  h.engine.listener.onComplete(id, '');
  assert.deepEqual(h.texts, ['请检查登录问题']);
  assert.equal(h.statuses.at(-1), '结束');
  assert.equal(h.engine.shutdowns, 1);
  assert.equal(h.timers.size, 0);
});

test('audio-end event 3 only enters recognition; it neither completes nor discards final results', async () => {
  const h = harness();
  await h.start();
  const id = h.engine.params.sessionId;
  h.engine.listener.onStart(id, '');
  h.engine.listener.onEvent(id, 3, 'audio ended');
  assert.equal(h.statuses.at(-1), '正在识别');
  assert.equal(h.texts.length, 0);
  assert.equal(h.engine.shutdowns, 0);
  const done = h.service.finish();
  h.engine.listener.onResult(id, { isFinal: true, isLast: false, result: '第一句。' });
  assert.equal(h.texts.length, 0);
  assert.equal(h.engine.shutdowns, 0);
  h.engine.listener.onResult(id, { isFinal: true, isLast: true, result: '第二句。' });
  await done;
  assert.deepEqual(h.texts, ['第一句。第二句。']);
  assert.equal(h.engine.shutdowns, 1);
});

test('cancel stops capture and suppresses all subsequent result callbacks', async () => {
  const h = harness();
  await h.start();
  const id = h.engine.params.sessionId;
  await h.service.cancel();
  h.engine.listener.onResult(id, { isFinal: true, isLast: true, result: '不应回填' });
  h.engine.listener.onComplete(id, '');
  assert.equal(h.texts.length, 0);
  assert.equal(h.engine.cancelled, 1);
  assert.equal(h.engine.shutdowns, 1);
  assert.equal(h.statuses.at(-1), '已取消');
});

test('cancelling during the permission prompt never starts recognition after permission resolves', async () => {
  const permission = deferred();
  const h = harness({ permissionPromise: permission.promise });
  const pending = h.start();
  await h.service.cancel();
  permission.resolve({ authResults: [0] });
  await pending;
  assert.equal(h.creations(), 0);
});

test('cancelling during engine creation releases a late engine without starting capture', async () => {
  const creation = deferred();
  const h = harness({ enginePromise: creation.promise });
  const pending = h.start();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(h.creations(), 1);
  await h.service.cancel();
  creation.resolve(h.engine);
  await pending;
  assert.equal(h.engine.started, 0);
  assert.equal(h.engine.shutdowns, 1);
});

test('a final-result timeout rejects finish and releases the recognizer', async () => {
  const h = harness();
  await h.start();
  const id = h.engine.params.sessionId;
  h.engine.listener.onStart(id, '');
  const failed = assert.rejects(h.service.finish(), /等待超时/);
  const timer = [...h.timers.values()][0];
  assert.ok(timer.duration <= 10000, 'Finishing must have a bounded wait.');
  timer.callback();
  await failed;
  assert.equal(h.engine.cancelled, 1);
  assert.equal(h.engine.shutdowns, 1);
});

test('completion without any final text never inserts a placeholder or sample transcript', async () => {
  const h = harness();
  await h.start();
  const id = h.engine.params.sessionId;
  h.engine.listener.onResult(id, { isFinal: false, isLast: false, result: '尚未确认的识别结果' });
  h.engine.listener.onComplete(id, '');
  assert.equal(h.texts.length, 0);
  assert.equal(h.statuses.at(-1), '结束');
  assert.equal(h.engine.shutdowns, 1);
});

test('recognizer errors release resources and do not commit buffered sentence fragments', async () => {
  const h = harness();
  await h.start();
  const id = h.engine.params.sessionId;
  h.engine.listener.onResult(id, { isFinal: true, isLast: false, result: '未完成的输入' });
  h.engine.listener.onError(id, 1002200006, 'engine busy');
  assert.match(h.statuses.at(-1), /^识别失败：/);
  assert.equal(h.texts.length, 0);
  assert.equal(h.engine.cancelled, 1);
  assert.equal(h.engine.shutdowns, 1);
});
