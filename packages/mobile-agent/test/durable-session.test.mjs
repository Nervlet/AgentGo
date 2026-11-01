import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { AssistantMessageEventStream } from '@earendil-works/pi-ai';
import { openNodeSqliteStorage } from '@earendil-works/pi-durable/storage/sqlite/node';
import { openDurableSession } from '../src/durable-session.mjs';
import { readDurableView } from '../src/durable-view.mjs';
import tools from '../src/tools.json' with { type: 'json' };
const model = { id: 'fake', name: 'Fake', provider: 'test', api: 'openai-completions', baseUrl: 'https://model.example/v1', reasoning: false,
  input: ['text'], cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 }, contextWindow: 32000, maxTokens: 1000 };
const usage = { input: 1, output: 1, cacheRead: 0, cacheWrite: 0, totalTokens: 2, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } };
function stream(content, stopReason = 'stop') {
  const message = { role: 'assistant', content, api: model.api, provider: model.provider, model: model.id, stopReason, timestamp: Date.now(), usage };
  const value = new AssistantMessageEventStream();
  queueMicrotask(() => { value.push({ type: 'start', partial: message }); value.push({ type: 'done', reason: stopReason, message }); value.end(message); }); return value;
}

test('real Durable persists a model/tool loop and deduplicates a submission across SQLite reopen', { timeout: 10000 }, async () => {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-durable-')); const file = path.join(directory, 'session.db');
  let requests = 0; const invocations = [], events = [];
  const options = { selection: { provider: 'test', modelId: 'fake' }, instructions: 'Use App tools.', catalog: () => tools, lookup: async () => undefined,
    invoke: async (...args) => { invocations.push(args); return '{"targets":[]}'; },
    models: { getAuth: async () => undefined, getModel: () => model, streamSimple: () => ++requests === 1 ? stream([{ type: 'toolCall', id: 'query', name: 'codemode', arguments: { code: 'await tool_search({query:"find_targets"}); text(await tools.find_targets({}));' } }], 'toolUse') : stream([{ type: 'text', text: '已查询' }]) } };
  let session;
  try {
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    session.subscribe(event => events.push(event));
    assert.equal((await session.submit('request-a', '查询机器')).status, 'done');
    assert.equal(requests, 2); assert.equal(invocations.length, 1);
    assert.ok(session.state.messages.some(message => message.role === 'toolResult'));
    assert.ok(events.some(event => event.type === 'tool_execution_end'));
    assert.ok(events.filter(event => event.type.startsWith('tool_execution_')).every(event => event.toolCallId === 'query'));
    await session.close();
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    assert.equal((await session.submit('request-a', '查询机器')).status, 'done');
    assert.equal(requests, 2); assert.equal(invocations.length, 1);
  } finally { await session?.close(); await rm(directory, { recursive: true }); }
});

test('a native mutation accepted before engine loss is reconciled by the same operation ID', { timeout: 10000 }, async t => {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-recovery-')), file = path.join(directory, 'session.db');
  t.after(() => rm(directory, { recursive: true }));
  let session, ready, physicalCalls = 0, requests = 0;
  const started = new Promise(resolve => { ready = resolve; }); const ledger = new Map(), ids = [], lookups = [];
  const options = { selection: { provider: 'test', modelId: 'fake' }, instructions: 'Use App tools.', catalog: () => tools, lookup: async id => { lookups.push(id); return ledger.get(id); },
    invoke: async (id, _name, _args, signal) => {
      ids.push(id); if (ledger.has(id)) return ledger.get(id).result;
      physicalCalls++; ledger.set(id, { state: 'completed', result: '{"jobId":"original-job"}' }); ready();
      return new Promise((_resolve, reject) => signal.addEventListener('abort', () => reject(Error('engine lost')), { once: true }));
    }, models: { getAuth: async () => undefined, getModel: () => model, streamSimple: () => ++requests === 1 ? stream([{ type: 'toolCall', id: 'cancel', name: 'codemode', arguments: { code: 'await tool_search({query:"cancel_job"}); text(await tools.cancel_job({jobId:"original-job"}));' } }], 'toolUse') : stream([{ type: 'text', text: '结果已核对' }]) } };
  try {
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    const interrupted = session.submit('same-submission', '取消原任务').catch(error => error);
    await started; await session.close(); await interrupted;
    const readOnly = await readDurableView({ storage: await openNodeSqliteStorage(file), models: options.models });
    assert.equal(physicalCalls, 1); assert.equal(requests, 1); assert.equal(lookups.length, 0);
    assert.equal(readOnly.messages.filter(message => message.role === 'user').length, 1);
    assert.equal(readOnly.modelId, 'fake');
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    assert.equal((await session.submit('same-submission', '取消原任务')).status, 'done');
    assert.equal(physicalCalls, 1); assert.equal(ids.length, 1); assert.deepEqual(lookups, ids);
    assert.equal(session.state.messages.filter(message => message.role === 'user').length, 1);
    assert.match(JSON.stringify(session.state.messages), /original-job/);
  } finally { await session?.close(); }
});

test('interrupted Codemode never replays its script or a completed child mutation', { timeout: 10000 }, async t => {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-script-')), file = path.join(directory, 'session.db');
  t.after(() => rm(directory, { recursive: true }));
  let session, childDone, childTaskId, invocations = 0, requests = 0;
  const child = new Promise(resolve => { childDone = resolve; });
  const options = { selection: { provider: 'test', modelId: 'fake' }, instructions: 'Use App tools.', catalog: () => tools, lookup: async () => undefined,
    invoke: async () => { invocations++; return '{"jobId":"already-cancelled"}'; },
    retire: async id => { childTaskId = Number(id.slice('durable-'.length)); childDone(); },
    models: { getAuth: async () => undefined, getModel: () => model, streamSimple: () => ++requests === 1 ? stream([{ type: 'toolCall', id: 'script', name: 'codemode', arguments: {
      code: 'await tool_search({query:"cancel_job"}); await tools.cancel_job({jobId:"original"}); await new Promise(() => {});'
    } }], 'toolUse') : stream([{ type: 'text', text: '脚本中断后查询原任务' }]) } };
  try {
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    const interrupted = session.submit('script-submission', '取消原任务').catch(error => error);
    await child; await session.close(); await interrupted;
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    assert.equal((await session.submit('script-submission', '取消原任务')).status, 'done');
    assert.equal(invocations, 1);
    assert.ok(session.state.messages.some(message => message.role === 'toolResult' && message.toolName === 'codemode' && message.isError));
    const savedChild = await session.harness.getTask(childTaskId, {});
    assert.equal(savedChild.kind, 'agentgo.tool-invocation'); assert.equal(savedChild.state.outcome.status, 'completed');
    assert.match(savedChild.state.outcome.result.text, /already-cancelled/);
  } finally { await session?.close(); }
});

test('Codemode store is committed as a conversation document and survives a new prompt after reopen', { timeout: 10000 }, async t => {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-script-store-')), file = path.join(directory, 'session.db');
  t.after(() => rm(directory, { recursive: true }));
  let session, requests = 0;
  const options = { selection: { provider: 'test', modelId: 'fake' }, instructions: 'Use store.', catalog: () => tools, lookup: async () => undefined, invoke: async () => '{}',
    models: { getAuth: async () => undefined, getModel: () => model, streamSimple: () => {
      requests++;
      return requests % 2 === 0 ? stream([{ type: 'text', text: '完成' }]) : stream([{ type: 'toolCall', id: 'store-' + requests, name: 'codemode', arguments: {
        code: requests === 1 ? 'store("value", {jobId:"persisted-job"}); text("saved")' : 'text(load("value"));'
      } }], 'toolUse');
    } } };
  try {
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    await session.submit('save', '记住任务'); await session.close();
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    await session.submit('load', '读取刚才的任务');
    const result = session.state.messages.filter(message => message.role === 'toolResult').at(-1);
    assert.equal(result.isError, false); assert.match(JSON.stringify(result.content), /persisted-job/);
  } finally { await session?.close(); }
});

test('Codemode completes more than 100 calls, retires receipts only after Pi commits and never replays after reopen', { timeout: 20000 }, async t => {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-long-script-')), file = path.join(directory, 'session.db');
  t.after(() => rm(directory, { recursive: true }));
  let session, requests = 0; const invocations = [], retired = [], receipts = new Set();
  const options = { selection: { provider: 'test', modelId: 'fake' }, instructions: 'Query all targets.', catalog: () => tools, lookup: async () => undefined,
    invoke: async id => { invocations.push(id); receipts.add(id); return '{"targets":[]}'; },
    retire: async id => {
      const task = await session.harness.getTask(Number(id.slice(8)), {});
      assert.equal(task.state.status, 'terminal'); assert.equal(task.state.outcome.status, 'completed');
      retired.push(id); receipts.delete(id);
    },
    models: { getAuth: async () => undefined, getModel: () => model, streamSimple: () => {
      requests++;
      return requests > 6 ? stream([{ type: 'text', text: '全部查询完成' }]) : stream([{ type: 'toolCall', id: 'batch-' + requests, name: 'codemode', arguments: {
        code: 'await tool_search({query:"find_targets"}); for (let i = 0; i < 21; i++) await tools.find_targets({query:"target-" + i}); text("batch complete");'
      } }], 'toolUse');
    } } };
  try {
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    assert.equal((await session.submit('long-script', '查询所有目标')).status, 'done');
    assert.equal(invocations.length, 126); assert.equal(new Set(invocations).size, 126); assert.equal(requests, 7);
    assert.deepEqual(retired, invocations); assert.equal(receipts.size, 0);
    const results = session.state.messages.filter(message => message.role === 'toolResult');
    assert.equal(results.length, 6); assert.ok(results.every(message => !message.isError));
    await session.close();
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    assert.equal((await session.submit('long-script', '查询所有目标')).status, 'done');
    assert.equal(invocations.length, 126); assert.equal(requests, 7);
  } finally { await session?.close(); }
});

test('a passive viewer cancels persisted work without credentials and sweeps only terminal native receipts', { timeout: 10000 }, async t => {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-passive-stop-')), file = path.join(directory, 'session.db');
  t.after(() => rm(directory, {recursive:true}));
  let session, ready, requests = 0, operation;
  const started = new Promise(resolve => {ready = resolve;});
  const options = {selection:{provider:'test',modelId:'fake'},instructions:'Query targets.',catalog:() => tools,lookup:async () => undefined,
    invoke:async (id, _name, _args, signal) => {
      operation = id; ready();
      return new Promise((_resolve, reject) => signal.addEventListener('abort', () => reject(Error('engine closed')), {once:true}));
    }, models:{getAuth: async () => undefined, getModel:() => model,streamSimple:() => {
      requests++; return stream([{type:'toolCall',id:'query',name:'codemode',arguments:{code:'await tool_search({query:"find_targets"}); text(await tools.find_targets({}));'}}], 'toolUse');
    }} };
  try {
    session = await openDurableSession({...options,storage:await openNodeSqliteStorage(file)});
    const pending = session.submit('cancel-offline', 'query').catch(error => error); await started; await session.close(); await pending;
    const view = extra => openNodeSqliteStorage(file).then(storage => readDurableView({storage,models:{getAuth: async () => undefined, getModel:() => undefined},requestId:'cancel-offline',receiptIds:[operation,'durable-999999','durable-9007199254740993'],...extra}));
    const before = await view(); assert.equal(before.execution.status, 'running'); assert.deepEqual(before.retiredReceipts, []);
    const cancelled = await view({abort:true});
    assert.equal(cancelled.execution.status, 'interrupted'); assert.equal(cancelled.execution.requestStatus, 'unanswered'); assert.deepEqual(cancelled.retiredReceipts, [operation]);
    assert.equal(requests, 1);
    session = await openDurableSession({...options,storage:await openNodeSqliteStorage(file)});
    assert.equal((await session.submit('cancel-offline', 'query')).status, 'unanswered'); assert.equal(requests, 1);
  } finally {await session?.close();}
});

test('explicit stop after more than 20 model requests remains cancelled after reopening the same submission', { timeout: 10000 }, async t => {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-stop-')), file = path.join(directory, 'session.db');
  t.after(() => rm(directory, { recursive: true }));
  let session, ready, requests = 0;
  const started = new Promise(resolve => { ready = resolve; });
  const options = { selection: { provider: 'test', modelId: 'fake' }, instructions: 'Wait.', catalog: () => tools, lookup: async () => undefined, invoke: async () => '{}',
    models: { getAuth: async () => undefined, getModel: () => model, streamSimple: (_model, _input, options) => {
      requests++;
      if (requests <= 21) return stream([{ type: 'toolCall', id: 'query-' + requests, name: 'codemode', arguments: { code: 'await tool_search({query:"find_targets"}); text(await tools.find_targets({}));' } }], 'toolUse');
      const response = new AssistantMessageEventStream();
      options.signal.addEventListener('abort', () => {
        const error = { role: 'assistant', content: [], api: model.api, provider: model.provider, model: model.id, stopReason: 'aborted', timestamp: Date.now(), usage };
        response.push({ type: 'error', reason: 'aborted', error }); response.end(error);
      }, { once: true });
      ready(); return response;
    } } };
  try {
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    const running = session.submit('stopped', '等待'); await started; await session.stop();
    assert.equal((await running).status, 'unanswered'); await session.close();
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    assert.equal((await session.submit('stopped', '等待')).status, 'unanswered'); assert.equal(requests, 22);
    assert.equal(session.state.messages.filter(message => message.role === 'toolResult').length, 21);
  } finally { await session?.close(); }
});

test('closing cancels execution before waiting for a slow UI subscriber', { timeout: 10000 }, async t => {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-observer-')), file = path.join(directory, 'session.db');
  t.after(() => rm(directory, { recursive: true }));
  let observing, release, signal;
  const observer = new Promise(resolve => { observing = resolve; }), held = new Promise(resolve => { release = resolve; });
  const session = await openDurableSession({ storage: await openNodeSqliteStorage(file), selection: { provider: 'test', modelId: 'fake' },
    instructions: 'Wait.', catalog: () => tools, lookup: async () => undefined, invoke: async () => '{}',
    models: { getAuth: async () => undefined, getModel: () => model, streamSimple: (_model, _input, options) => {
      signal = options.signal; const response = new AssistantMessageEventStream();
      const message = { role: 'assistant', content: [{ type: 'text', text: '正在执行' }], api: model.api, provider: model.provider, model: model.id, stopReason: 'stop', timestamp: Date.now(), usage };
      queueMicrotask(() => response.push({ type: 'start', partial: message }));
      signal.addEventListener('abort', () => { const error = { ...message, stopReason: 'aborted' }; response.push({ type: 'error', reason: 'aborted', error }); response.end(error); }, { once: true });
      return response;
    } } });
  session.subscribe(async value => { if (value.type === 'message_start' && value.message.role === 'assistant') { observing(); await held; } });
  const running = session.submit('slow-ui', '继续').catch(error => error);
  try {
    await observer; const closing = session.close(); await new Promise(resolve => setTimeout(resolve, 5));
    assert.equal(signal.aborted, true); release(); await closing; await running;
  } finally { release(); await session.close(); }
});

test('editing latest input forks real Pi context in the same SQLite session and survives reopen', { timeout: 15000 }, async t => {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-edit-')), file = path.join(directory, 'session.db');
  t.after(() => rm(directory, { recursive: true }));
  const contexts = [], cache = {};
  const options = { selection: { provider: 'test', modelId: 'fake' }, instructions: 'Test', catalog: () => [], lookup: async () => undefined, invoke: async () => '', cache,
    models: { getAuth: async () => undefined, getModel: () => model, streamSimple: (_model, ctx) => { contexts.push(structuredClone(ctx.messages)); return stream([{ type: 'text', text: 'answer-' + contexts.length }]); } } };
  let session;
  try {
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    await session.submit('first', 'keep this'); await session.submit('second', 'replace this');
    let view = await session.reader.read();
    const selected = view.messages.filter(message => message.role === 'user').at(-1).piEntryId;
    await session.close();
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file), replacement: { entryId: selected, requestId: 'edit', prompt: 'new question' } });
    await session.submit('edit', 'new question'); await session.close();
    assert.deepEqual(contexts.at(-1).filter(message => message.role === 'user').map(message => typeof message.content === 'string' ? message.content : message.content[0].text), ['keep this', 'new question']);
    assert.ok(!JSON.stringify(contexts.at(-1)).includes('answer-2'));
    view = await readDurableView({ storage: await openNodeSqliteStorage(file), models: options.models, cache });
    assert.deepEqual(view.messages.filter(message => message.role === 'user').map(message => message.text), ['keep this', 'new question']);
    const navigation = await readDurableView({ storage: await openNodeSqliteStorage(file), models: options.models, cache, navigation: true });
    assert.equal(navigation.navigation.anchors.length, 4);
    assert.equal(view.messages[0].runId, 'first');
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file), replacement: { entryId: selected, requestId: 'edit', prompt: 'new question' } });
    await session.submit('edit', 'new question'); assert.equal(contexts.length, 3); await session.close();
    await assert.rejects(openDurableSession({ ...options, storage: await openNodeSqliteStorage(file), replacement: { entryId: selected, requestId: 'stale', prompt: 'stale question' } }), /只能编辑/);
  } finally { await session?.close(); }
});

test('editing the first input starts an empty context and deduplicates before admission', { timeout: 10000 }, async t => {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-first-edit-')), file = path.join(directory, 'session.db');
  t.after(() => rm(directory, { recursive: true }));
  const contexts = [];
  const options = { selection: { provider: 'test', modelId: 'fake' }, instructions: 'Test', catalog: () => [], lookup: async () => undefined, invoke: async () => '',
    models: { getAuth: async () => undefined, getModel: () => model, streamSimple: (_model, ctx) => { contexts.push(structuredClone(ctx.messages)); return stream([{ type: 'text', text: 'answer' }]); } } };
  let session;
  try {
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    await session.submit('first', 'old'); const entryId = (await session.reader.read()).messages[0].piEntryId; await session.close();
    const replacement = { entryId, requestId: 'edit', prompt: 'new' };
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file), replacement });
    const id = session.root.id; await session.close();
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file), replacement });
    assert.equal(session.root.id, id); await session.submit('edit', 'new');
    assert.equal(contexts.at(-1).filter(message => message.role === 'user').length, 1);
    assert.ok(!JSON.stringify(contexts.at(-1)).includes('old'));
  } finally { await session?.close(); }
});

for (const mode of ['continue', 'retry']) test(mode + ' recovers the failed model call without adding input or replaying a completed mutation', { timeout: 10000 }, async t => {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-manual-recovery-')), file = path.join(directory, 'session.db');
  t.after(() => rm(directory, { recursive: true }));
  let session, requests = 0, invocations = 0; const contexts = [];
  const options = { selection: { provider: 'test', modelId: 'fake' }, instructions: 'Use tools.', catalog: () => tools, lookup: async () => undefined,
    invoke: async () => { invocations++; return '{"jobId":"completed-mutation"}'; },
    models: { getAuth: async () => undefined, getModel: () => model, streamSimple: (_m, input) => {
      contexts.push(input.messages); requests++;
      if (requests === 1) return stream([{ type: 'toolCall', id: 'mutation', name: 'codemode', arguments: { code: 'await tool_search({query:"cancel_job"}); text(await tools.cancel_job({jobId:"original"}));' } }], 'toolUse');
      return stream([{ type: 'text', text: requests === 2 ? 'failed partial' : 'Recovered' }], requests === 2 ? 'error' : 'stop');
    } } };
  try {
    session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    assert.equal((await session.submit('original', 'Cancel original job')).status, 'unanswered');
    const before = await session.reader.read(); const revision = before.history.revision;
    assert.equal(invocations, 1); assert.equal(before.execution.status, 'failed');
    await assert.rejects(session.recover('stale', mode, '0'), /chat has changed/);
    await session.close(); session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    assert.equal((await session.recover('recovery', mode, revision)).status, 'done');
    assert.equal(requests, 3); assert.equal(invocations, 1);
    const after = await session.reader.read();
    assert.equal(after.execution.status, 'idle');
    const navigation = await session.reader.read({ navigation: true });
    assert.equal(navigation.navigation.total, 2);
    assert.deepEqual(navigation.navigation.anchors.map(item => item.role), ['user', 'assistant']);
    await assert.rejects(session.recover('no-unfinished-request', mode, after.history.revision), /no unfinished model request/);
    assert.equal(after.messages.filter(m => m.role === 'user').length, 1);
    for (const message of before.messages) assert.ok(after.messages.some(m => m.piEntryId === message.piEntryId));
    assert.ok(contexts[2].some(m => m.role === 'toolResult'));
    assert.ok(!contexts[2].some(m => m.role === 'assistant' && m.stopReason === 'error'));
    await session.close(); session = await openDurableSession({ ...options, storage: await openNodeSqliteStorage(file) });
    assert.equal((await session.recover('recovery', mode, revision)).status, 'done');
    assert.equal(requests, 3); assert.equal((await session.reader.execution()).status, 'idle');
    assert.equal((await session.reader.read({ navigation: true })).navigation.total, 2);
    await assert.rejects(session.recover('recovery', mode, '0'), /不同内容/);
  } finally { await session?.close(); }
});
