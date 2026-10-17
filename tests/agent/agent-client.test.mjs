import { test } from 'node:test';
import { messageEventData } from '../helpers/agent-fixtures.mjs';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

import { agentAccountModel as accountModel } from '../helpers/agent-account-model.mjs';
const { applyAgentEvent } = loadEts('entry/src/main/ets/core/agent/AgentState.ets');
const when = '2026-09-11T06:00:00.000Z';
const empty = () => ({ sessionId: 'task-1', cwd: '/work/project', projectId: 'project-1', title: 'Task',
  status: 'idle', activeRunId: null, latestSeq: 0, updatedAt: when, messages: [] });
const event = (seq, type, data = {}, runId = 'run-1') => ({ sessionId: 'task-1', runId, seq, type, time: when, data: messageEventData(type, data) });

function rpcHarness(onEvent = () => {}, send = async () => {}, onClosed = () => {}) {
  const timers = new Map(), sent = [];
  let nextTimer = 0;
  const { AgentRpcClient, AgentRemoteError } = loadEts('entry/src/main/ets/core/agent/AgentRpcClient.ets', {}, {
    setTimeout(fn) { const id = ++nextTimer; timers.set(id, fn); return id; },
    clearTimeout(id) { timers.delete(id); }
  });
  const rpc = new AgentRpcClient({ send(value) { sent.push(value); return send(value); } }, onEvent, onClosed);
  return { rpc, sent, timers, AgentRemoteError, expire() { const waiting = [...timers.values()]; timers.clear(); waiting.forEach(fn => fn()); } };
}

function cacheHarness(initial) {
  const path = '/app/agent-sessions-v1.json';
  const files = new Map(initial === undefined ? [] : [[path, Buffer.from(JSON.stringify(initial))]]);
  const handles = new Map(); let nextFd = 0, failing = '';
  const fileIo = {
    OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
    accessSync(name) { return files.has(name); },
    statSync(name) { return { size: files.get(name).byteLength }; },
    readTextSync(name) { return files.get(name).toString('utf8'); },
    openSync(name) {
      if (failing === 'open') throw Error('open failed');
      files.set(name, Buffer.alloc(0)); const fd = ++nextFd; handles.set(fd, name); return { fd, path: name };
    },
    writeSync(fd, value) {
      if (failing === 'write') return 0;
      const part = Buffer.from(value).subarray(0, 37), name = handles.get(fd);
      files.set(name, Buffer.concat([files.get(name), part])); return part.length;
    },
    fsyncSync() { if (failing === 'fsync') throw Error('fsync failed'); },
    closeSync(file) { handles.delete(file.fd); },
    renameSync(from, to) {
      if (failing === 'rename') throw Error('rename failed');
      files.set(to, files.get(from)); files.delete(from);
    }
  };
  const { AgentSessionCache } = loadEts('entry/src/main/ets/core/agent/AgentSessionCache.ets', {
    '@kit.CoreFileKit': { fileIo }, '@kit.ArkTS': { util: { TextEncoder: class {
      encodeInto(value) { return new TextEncoder().encode(value); }
    } } }, './AgentAccount': accountModel
  });
  return { cache: new AgentSessionCache({ filesDir: '/app' }),
    disk: () => JSON.parse(files.get(path).toString()), text: () => files.get(path)?.toString(),
    fail: value => { failing = value; }, handles,
    replace: value => files.set(path, Buffer.from(JSON.stringify(value))) };
}
const local = (taskId = 'task-1') => ({ taskId, accountId: 'account-1', enabled: true,
  pending: { requestId: 'request-1', prompt: '修复登录流程 😀', accountId: 'account-1',
    target: JSON.stringify(['host-1', 'example.test', 22, 'dev', '/work/project']),
    model: { provider: 'deepseek', modelId: 'test-model', baseUrl: 'https://models.example.test/v1' } } });

test('RPC frames are strict LF JSONL, support arbitrary chunk boundaries and Unicode line separators', async () => {
  const events = [], h = rpcHarness(value => events.push(value));
  const waiting = h.rpc.request('hello', { protocolVersion: 3 });
  const request = JSON.parse(h.sent[0]);
  assert.equal(h.sent[0].endsWith('\n'), true);
  const text = 'first\u2028第二段\u2029emoji 😀';
  const packet = JSON.stringify({ v: 3, event: event(1, 'message.delta', { messageId: 'message-1', delta: text }) }) + '\n' +
    JSON.stringify({ v: 3, id: request.id, result: { version: 'fixture' } }) + '\n';
  for (let index = 0; index < packet.length; index++) h.rpc.receive(packet[index]);
  assert.equal(events.length, 1);
  assert.equal(events[0].data.delta, text);
  assert.equal((await waiting).version, 'fixture');
  assert.equal(h.timers.size, 0);
});

test('RPC correlates out-of-order replies and ignores duplicate or late response IDs', async () => {
  const h = rpcHarness();
  const one = h.rpc.request('session.read', { sessionId: 'task-1' });
  const two = h.rpc.request('plugins.list', {});
  const [first, second] = h.sent.map(line => JSON.parse(line));
  h.rpc.receive(JSON.stringify({ v: 3, id: second.id, result: { version: 'two' } }) + '\n');
  h.rpc.receive(JSON.stringify({ v: 3, id: first.id, result: { version: 'one' } }) + '\n');
  h.rpc.receive(JSON.stringify({ v: 3, id: first.id, result: { version: 'duplicate' } }) + '\n');
  assert.equal((await one).version, 'one'); assert.equal((await two).version, 'two');
  assert.equal(h.timers.size, 0);
});

test('RPC timeout and disconnect reject pending requests and never retry side effects', async () => {
  const h = rpcHarness();
  const timed = assert.rejects(h.rpc.request('run.start', { requestId: 'stable-request' }), /超时/);
  h.expire(); await timed;
  const closed = assert.rejects(h.rpc.request('run.stop', { runId: 'run-1' }), /断开/);
  h.rpc.close(); await closed;
  await assert.rejects(h.rpc.request('hello', {}), /断开/);
  assert.equal(h.sent.length, 2); assert.equal(h.timers.size, 0);
});

test('RPC preserves explicit server rejection codes separately from uncertain transport failure', async () => {
  const h = rpcHarness();
  const rejected = assert.rejects(h.rpc.request('run.start', {}), error => {
    assert.ok(error instanceof h.AgentRemoteError); assert.equal(error.code, 'MODEL_NOT_FOUND'); return true;
  });
  const { id } = JSON.parse(h.sent[0]);
  h.rpc.receive(JSON.stringify({ v: 3, id, error: { code: 'MODEL_NOT_FOUND', message: 'Model unavailable' } }) + '\n');
  await rejected;
  const timed = assert.rejects(h.rpc.request('run.start', {}), error => {
    assert.equal(error instanceof h.AgentRemoteError, false); return true;
  });
  h.expire(); await timed;
});

test('RPC close callback fires exactly once for idle protocol faults and recursive transport cleanup', async () => {
  const reasons = [];
  let h;
  h = rpcHarness(() => {}, async () => {}, reason => { reasons.push(reason); h.rpc.close('recursive'); });
  h.rpc.receive('invalid frame\n');
  h.rpc.close('manual'); h.rpc.receive('more invalid frames\n');
  assert.equal(reasons.length, 1); assert.match(reasons[0], /协议/);
  await assert.rejects(h.rpc.request('hello', {}), /断开/);
  const pendingHarness = rpcHarness(() => {}, async () => {}, () => { throw Error('UI callback failed'); });
  const pending = assert.rejects(pendingHarness.rpc.request('hello', {}), /closed for test/);
  assert.doesNotThrow(() => pendingHarness.rpc.close('closed for test'));
  await pending; assert.equal(pendingHarness.timers.size, 0);
});

test('RPC encoding errors and synchronous or asynchronous wire failures do not leak timers', async () => {
  const h = rpcHarness(); const circular = {}; circular.self = circular;
  await assert.rejects(h.rpc.request('run.start', circular), /编码/);
  assert.equal(h.sent.length, 0); assert.equal(h.timers.size, 0);
  for (const send of [() => { throw Error('fixture'); }, async () => { throw Error('fixture'); }]) {
    const failed = rpcHarness(() => {}, send);
    await assert.rejects(failed.rpc.request('run.start', {}), /发送失败/);
    assert.equal(failed.timers.size, 0);
  }
});

test('RPC malformed frames, oversized fragments and invalid events close pending requests without passing through raw bodies', async () => {
  for (const packet of ['not json\n', JSON.stringify({ v: 1 }) + '\n', 'x'.repeat(4 * 1024 * 1024 + 1),
    JSON.stringify({ v: 3, event: { ...event(1, 'message.delta'), data: [] } }) + '\n',
    JSON.stringify({ v: 3, event: { ...event(1, 'message.delta'), time: 'invalid' } }) + '\n',
    JSON.stringify({ v: 3, event: { ...event(1, 'message.delta'), runId: undefined } }) + '\n']) {
    const h = rpcHarness(() => assert.fail('invalid event delivered'));
    const rejected = assert.rejects(h.rpc.request('hello', {}));
    h.rpc.receive(packet); await rejected; assert.equal(h.timers.size, 0);
  }
  const h = rpcHarness(() => { throw Error('listener failed'); });
  const rejected = assert.rejects(h.rpc.request('hello', {}), /未能处理/);
  assert.doesNotThrow(() => h.rpc.receive(JSON.stringify({ v: 3, event: event(1, 'run.started', { prompt: 'hello' }) }) + '\n'));
  await rejected;
});

test('event reduction applies streamed text, ignores duplicates and rejects gaps without advancing the cursor', () => {
  const original = empty();
  const started = applyAgentEvent(original, event(1, 'run.started', { prompt: 'hello' }));
  const first = applyAgentEvent(started, event(2, 'message.delta', { messageId: 'assistant-1', delta: '你' }));
  const second = applyAgentEvent(first, event(3, 'message.delta', { messageId: 'assistant-1', delta: '好' }));
  assert.equal(second.messages[1].text, '你好');
  assert.equal(original.messages.length, 0); assert.equal(first.messages[1].text, '你');
  assert.equal(applyAgentEvent(second, event(3, 'message.delta', { messageId: 'assistant-1', delta: '好' })), second);
  assert.equal(applyAgentEvent(second, { ...event(4, 'run.completed'), sessionId: 'other-task' }), second);
  assert.throws(() => applyAgentEvent(second, event(5, 'run.completed')), /缺口/);
  assert.equal(second.latestSeq, 3);
  const completed = applyAgentEvent(second, event(4, 'message.completed', { messageId: 'assistant-1', text: '你好！' }));
  assert.equal(completed.messages[1].text, '你好！');
  assert.throws(() => applyAgentEvent(completed, event(5, 'run.completed', {}, 'other-run')), /标识/);
  assert.throws(() => applyAgentEvent(completed, event(5, 'message.delta', { messageId: 'assistant-1', delta: 1 })), /消息/);
});

test('tool execution remains running until the run finishes or is interrupted', () => {
  let state = applyAgentEvent(empty(), event(1, 'run.started', { prompt: 'hello' }));
  state = applyAgentEvent(state, event(2, 'tool.started', { toolCallId: 't1', toolName: 'bash', input: { command: 'pwd' } }));
  assert.equal(state.status, 'running');
  state = applyAgentEvent(state, event(3, 'tool.completed', { toolCallId: 't1', toolName: 'bash', text: '/project', isError: false }));
  assert.equal(state.status, 'running');
  state = applyAgentEvent(state, event(4, 'run.interrupted', { code: 'WORKER_EXIT', message: 'interrupted' }));
  assert.equal(state.status, 'interrupted'); assert.equal(state.activeRunId, null); assert.equal(state.lastError.code, 'WORKER_EXIT');
});

test('outbox is copied by whitelist on load and save, including untouched records with unexpected fields', () => {
  const dirty = local(); dirty.apiKey = 'top-level-secret'; dirty.credential = { apiKey: 'another-secret' };
  dirty.pending.credential = { apiKey: 'nested-secret' }; dirty.pending.model.apiKey = 'model-secret';
  const h = cacheHarness([dirty]);
  assert.equal(JSON.stringify(h.cache.get('task-1')).includes('secret'), false);
  const other = local('task-2'); other.privateKey = 'must-not-persist';
  h.cache.put(other);
  assert.equal(h.text().includes('secret'), false); assert.equal(h.text().includes('must-not-persist'), false);
  assert.equal(h.disk()[1].pending.prompt, '修复登录流程 😀');
  assert.equal(h.disk()[1].pending.target, local('task-2').pending.target);
  const returned = h.cache.get('task-1'); returned.pending.model.modelId = 'mutated';
  assert.equal(h.cache.get('task-1').pending.model.modelId, 'test-model');
  assert.equal(h.handles.size, 0);
});

test('outbox malformed or duplicate records leave the original file intact and cannot be overwritten', () => {
  for (const records of [[local(), local()], [{ ...local(), enabled: 'invalid' }], [{ ...local(), taskId: '' }],
    [{ ...local(), pending: { ...local().pending, requestId: '' } }],
    [{ ...local(), pending: { ...local().pending, target: undefined } }],
    [{ ...local(), pending: { ...local().pending, target: JSON.stringify({ apiKey: 'secret' }) } }],
    [{ ...local(), pending: { ...local().pending, target: 'x'.repeat(4097) } }],
    [{ ...local(), pending: { ...local().pending, model: { ...local().pending.model, baseUrl: { apiKey: 'secret' } } } }]]) {
    const h = cacheHarness(records), before = h.text();
    assert.throws(() => h.cache.get('task-1'), /损坏/);
    assert.throws(() => h.cache.put(local('task-2')), /损坏/);
    assert.equal(h.text(), before);
  }
  const h = cacheHarness();
  assert.throws(() => h.cache.put({ ...local(), pending: { ...local().pending, model: { ...local().pending.model, baseUrl: 'https://example.test?key=secret' } } }), /无效/);
  assert.equal(h.text(), undefined);
});

test('removed or unknown outbox providers fail closed without losing request identity or overwriting other sessions', () => {
  for (const provider of ['removed-provider', 'openai-compatible', 'unknown']) {
    const invalid = local(); invalid.pending.model.provider = provider;
    const h = cacheHarness([invalid, local('task-2')]), before = h.text();
    assert.throws(() => h.cache.get('task-1'), /不支持的模型供应商.*原文件已保留/);
    assert.throws(() => h.cache.put(local('task-3')), /不支持的模型供应商/);
    assert.throws(() => h.cache.remove('task-1'), /不支持的模型供应商/);
    assert.equal(h.text(), before);
    assert.equal(h.disk()[0].pending.requestId, 'request-1');
    assert.equal(h.disk()[1].taskId, 'task-2');
    assert.equal(h.handles.size, 0);
    const empty = cacheHarness();
    assert.throws(() => empty.cache.put(invalid), /发送记录无效/);
    assert.equal(empty.text(), undefined);
  }
});

test('outbox persistence failure at each atomic-write stage retains prior memory and disk, then retries successfully', () => {
  for (const stage of ['open', 'write', 'fsync', 'rename']) {
    const h = cacheHarness(); h.cache.put(local()); const before = h.text();
    h.fail(stage);
    assert.throws(() => h.cache.put({ ...local(), modelId: 'changed', pending: undefined }));
    assert.equal(h.text(), before); assert.equal(h.cache.get('task-1').modelId, undefined);
    assert.equal(h.cache.get('task-1').pending.requestId, 'request-1'); assert.equal(h.handles.size, 0);
    h.fail(''); h.cache.put({ ...local(), modelId: 'changed', pending: undefined });
    assert.equal(h.disk()[0].modelId, 'changed'); assert.equal(h.cache.get('task-1').pending, undefined);
  }
});

test('removing one local Agent session is atomic, leaves other outboxes untouched and is idempotent', () => {
  for (const stage of ['open', 'write', 'fsync', 'rename']) {
    const h = cacheHarness(); h.cache.put(local()); h.cache.put(local('task-2'));
    const before = h.text(); h.fail(stage);
    assert.throws(() => h.cache.remove('task-1'));
    assert.equal(h.text(), before); assert.equal(h.cache.get('task-1').pending.requestId, 'request-1');
    h.fail(''); h.cache.remove('task-1');
    assert.equal(h.cache.get('task-1').enabled, false); assert.equal(h.cache.get('task-1').pending, undefined);
    assert.equal(h.disk().length, 1); assert.equal(h.disk()[0].taskId, 'task-2');
    const remaining = h.text(); h.fail('open'); h.cache.remove('task-1'); assert.equal(h.text(), remaining);
  }
});

test('session model choices survive atomic persistence and restart separately from immutable pending runs', () => {
  const h=cacheHarness();
  h.cache.put({...local('task-one'),modelId:'deepseek-v4-pro'});
  h.cache.put({...local('task-two'),modelId:'deepseek-flash',pending:undefined});
  const reopened=cacheHarness(h.disk());
  assert.equal(reopened.cache.get('task-one').modelId,'deepseek-v4-pro');
  assert.equal(reopened.cache.get('task-two').modelId,'deepseek-flash');
  assert.equal(reopened.cache.get('task-one').pending.model.modelId,'test-model');
  const before=h.text(); h.fail('rename');
  assert.throws(()=>h.cache.put({...local('task-one'),modelId:'deepseek-flash'}),/rename failed/);
  assert.equal(h.text(),before); assert.equal(h.cache.get('task-one').modelId,'deepseek-v4-pro');
  for (const modelId of ['', 'bad\nmodel', 'x'.repeat(201), 42]) {
    assert.throws(()=>cacheHarness([{...local(),modelId}]).cache.load(),/损坏/);
  }
  assert.equal(cacheHarness([local()]).cache.get('task-1').modelId,undefined);
});

test('reasoning level is validated and persisted for session selection and its pending request separately',()=>{
 const selected={...local(),thinkingLevel:'low',pending:{...local().pending,model:{...local().pending.model,thinkingLevel:'max'}}};
 const h=cacheHarness();h.cache.put(selected);const reopened=cacheHarness(h.disk());
 assert.equal(reopened.cache.get('task-1').thinkingLevel,'low');assert.equal(reopened.cache.get('task-1').pending.model.thinkingLevel,'max');
 for(const invalid of ['ultra','',null,42]){
  assert.throws(()=>cacheHarness([{...selected,thinkingLevel:invalid}]).cache.load(),/损坏/);
  assert.throws(()=>cacheHarness([{...selected,pending:{...selected.pending,model:{...selected.pending.model,thinkingLevel:invalid}}}]).cache.load(),/损坏/);
 }
});

test('control and fork recovery cache whitelists safe metadata and waits for explicit draft acknowledgement',()=>{
 const record={...local(),pending:undefined,control:{requestId:'q-control',kind:'queue',target:local().pending.target,
  runId:'running-id',mode:'steer',prompt:'Supplement',credential:{apiKey:'control-secret'}},
  fork:{sourceSessionId:'source-session',messageId:'user-source',target:local().pending.target,apiKey:'fork-secret'},forkDraft:'Original question'};
 const h=cacheHarness();h.cache.put(record);const reopened=cacheHarness(h.disk());
 assert.equal(reopened.cache.get('task-1').control.prompt,'Supplement');
 assert.equal(reopened.cache.get('task-1').fork.sourceSessionId,'source-session');
 assert.equal(reopened.cache.get('task-1').forkDraft,'Original question');
 assert.equal(h.text().includes('secret'),false);
 for(const control of [{...record.control,kind:'other'},{...record.control,mode:'other'},{...record.control,target:'wrong'},{...record.control,runId:''}])
  assert.throws(()=>h.cache.put({...record,control}),/无效/);
 for(const fork of [{...record.fork,sourceSessionId:'task-1'},{...record.fork,messageId:''},{...record.fork,target:'wrong'}])
  assert.throws(()=>h.cache.put({...record,fork}),/无效/);
});

test('image outboxes survive restart with exact remote metadata and never retain binary payloads', () => {
  const record=local();record.pending.images=[{path:'/home/dev/.nervlet-attachments/photo.png',mimeType:'image/png',data:'must-not-persist',localPath:'/app/photo'}];
  record.control={requestId:'queue-1',kind:'queue',target:record.pending.target,runId:'run-1',prompt:'Follow image',mode:'followUp',images:record.pending.images};
  const h=cacheHarness();h.cache.put(record);
  const saved=h.cache.get(record.taskId);assert.equal(saved.pending.images[0].path,record.pending.images[0].path);
  assert.deepEqual(Object.keys(saved.pending.images[0]).sort(),['mimeType','path']);
  assert.deepEqual(Object.keys(saved.control.images[0]).sort(),['mimeType','path']);
  saved.pending.images[0].path='/changed';assert.equal(h.cache.get(record.taskId).pending.images[0].path,record.pending.images[0].path);
  assert.equal(h.text().includes('must-not-persist'),false);assert.equal(h.text().includes('/app/photo'),false);
  const restored=cacheHarness(h.disk()).cache.get(record.taskId);
  assert.equal(restored.pending.images[0].mimeType,'image/png');assert.equal(restored.control.images[0].path,record.pending.images[0].path);
});
test('corrupt image metadata is rejected without overwriting durable outboxes', () => {
  for(const images of [[{path:'relative.png',mimeType:'image/png'}],[{path:'/image',mimeType:'image/heic'}],
    [{path:'/image'+String.fromCharCode(0),mimeType:'image/png'}],Array.from({length:11},()=>({path:'/image',mimeType:'image/png'}))]){
    const record=local();record.pending.images=images;
    assert.throws(()=>cacheHarness([record]).cache.load(),/损坏/);
  }
  const record=local();record.control={requestId:'compact-1',kind:'compact',target:record.pending.target,prompt:'',images:[{path:'/image',mimeType:'image/png'}]};
  assert.throws(()=>cacheHarness([record]).cache.load(),/损坏/);
});

test('outbox persists draft ownership across process restart and rejects non-boolean flags',()=>{
 const value=local();value.pending.preserveDraft=true;const h=cacheHarness();h.cache.put(value);
 assert.equal(cacheHarness(h.disk()).cache.get(value.taskId).pending.preserveDraft,true);
 value.pending.preserveDraft='yes';assert.throws(()=>h.cache.put(value),/无效/);
});

test('fast mode survives the real cache round trip and rejects malformed values',()=>{
 const selected={...local(),fastMode:false,pending:{...local().pending,model:{...local().pending.model,fastMode:true}}};
 const h=cacheHarness();h.cache.put(selected);const reopened=cacheHarness(h.disk());
 assert.equal(reopened.cache.get('task-1').fastMode,false);
 assert.equal(reopened.cache.get('task-1').pending.model.fastMode,true);
 for(const invalid of ['true',1,null]){
  assert.throws(()=>cacheHarness([{...selected,fastMode:invalid}]).cache.load(),/损坏/);
  assert.throws(()=>cacheHarness([{...selected,pending:{...selected.pending,model:{...selected.pending.model,fastMode:invalid}}}]).cache.load(),/损坏/);
 }
});
