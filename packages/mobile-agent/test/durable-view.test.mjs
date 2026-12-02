import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { openNodeSqliteStorage } from '@earendil-works/pi-durable/storage/sqlite/node';
import { Harness, MemoryStorage, createRegistry, defineTask, defineExtension } from '@earendil-works/pi-durable';
import { BACKGROUND_CONTEXT as context } from '@earendil-works/chord/context';
import { readDurableView, createDurableReader } from '../src/durable-view.mjs';
import { createPhoneRuntime } from './phone-harness.mjs';

const emptyView = { sideMessages: [], fastMode: false, history: {total:0,revision:'0',before:undefined,after:undefined}, execution:{status:'idle',requestStatus:undefined,reason:undefined}, retiredReceipts:[] };
const selection = { provider: 'test', modelId: 'model', thinkingLevel: 'high' };
const models = { getAuth: async () => undefined, getModel: (provider, modelId) => provider === 'test' && modelId === 'model' ? { id: modelId, provider } : undefined,
  streamSimple: () => { throw Error('A viewer must not call a model'); } };

test('Pi background maintenance does not turn a completed request into an interrupted user task', async t => {
  const storage = new MemoryStorage(), registry = createRegistry();
  const maintenance = defineTask({name:'test.maintenance',version:1,initial:() => ({phase:'pending'}),phases:{pending:async () => {}}});
  registry.install(defineExtension({name:'test',tasks:[maintenance]}));
  const harness = await Harness.open(storage, {models,registry}, context); t.after(() => harness.close(context));
  const root = await harness.root(context);
  await root.commit(async tx => {
    const user = await tx.appendEntry(root.id, {kind:'pi.user',model:[{role:'user',content:'question',timestamp:0}]});
    const answer = await tx.appendEntry(root.id, {kind:'pi.assistant',model:[{role:'assistant',content:[{type:'text',text:'done'}],timestamp:1}]});
    await tx.createSubmission({conversationId:root.id,requestId:'completed',type:'input',status:'done',entry:user.id,answer:answer.id});
    await tx.createTask(maintenance, {}, {ownership:{kind:'conversation'},conversationId:root.id,background:true});
  }, context);
  const reader = createDurableReader(harness, root, storage);
  assert.equal((await reader.execution('completed')).status, 'idle');
  await root.commit(tx => tx.createTask(maintenance, {}, {ownership:{kind:'conversation'},conversationId:root.id}), context);
  assert.equal((await reader.execution('completed')).status, 'running', 'foreground durable work must still prevent a false idle state');
});

test('account reference and Pi model settings persist together and failed selection preserves them', async t => {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-view-'));
  t.after(() => rm(directory, { recursive: true }));
  const file = path.join(directory, 'session.db');
  const view = options => openNodeSqliteStorage(file).then(storage => readDurableView({ storage, models, ...options }));
  assert.deepEqual(await view({ selection, accountId: 'account-a' }), { ...selection, accountId: 'account-a', messages: [], ...emptyView });
  assert.deepEqual(await view(), { ...selection, accountId: 'account-a', messages: [], ...emptyView });
  await assert.rejects(view({ selection: { ...selection, modelId: 'missing' }, accountId: 'account-b' }), /模型服务/);
  assert.deepEqual(await view(), { ...selection, accountId: 'account-a', messages: [], ...emptyView });
  const changed = await view({ selection: { ...selection, thinkingLevel: 'off' }, accountId: 'account-b' });
  assert.equal(changed.accountId, 'account-b'); assert.equal(changed.thinkingLevel, 'off');
});

test('phone session bridge releases the SQLite owner before a following view and exposes no executable tools', { timeout: 10000 }, async () => {
  const packets = [], waiting = new Map();
  const runtime = createPhoneRuntime(packet => {
    packets.push(packet);
    if (packet.kind === 'session.result') { const resolve = waiting.get(packet.runId); waiting.delete(packet.runId); resolve(packet); }
  }, { models });
  const access = command => new Promise(resolve => { waiting.set(command.runId, resolve); runtime.receive({ taskId: 'global-view', kind: 'session', ...command }); });
  const first = await access({ runId: 'configure', selection, accountId: 'account-a' });
  assert.equal(first.error, undefined);
  const next = await access({ runId: 'read' });
  assert.deepEqual(JSON.parse(next.context), JSON.parse(JSON.stringify({ ...selection, accountId: 'account-a', messages: [], ...emptyView })));
  assert.equal(packets.some(packet => ['http', 'tool', 'tool.begin', 'mcp.http', 'event'].includes(packet.kind)), false);
  assert.equal(packets.filter(packet => packet.kind === 'storage' && packet.action === 'close').length, 2);
});

test('fast mode survives reopening and rejected selection preserves the previous setting', async t => {
  const directory = await mkdtemp(path.join(tmpdir(), 'agentgo-fast-view-'));
  t.after(() => rm(directory, { recursive: true }));
  const file = path.join(directory, 'session.db');
  const catalog = { getAuth: async () => undefined, getModel: (provider, id) => ({ provider, id }), streamSimple: models.streamSimple };
  const view = options => openNodeSqliteStorage(file).then(storage => readDurableView({ storage, models: catalog, ...options }));
  const selected = { provider: 'openai', modelId: 'gpt-6-astra', thinkingLevel: 'high', fastMode: true };
  assert.equal((await view({ selection: selected, accountId: 'a' })).fastMode, true);
  assert.equal((await view()).fastMode, true);
  await assert.rejects(view({ selection: { ...selected, provider: 'other' }, accountId: 'b' }), /unavailable/);
  assert.equal((await view()).fastMode, true);
  assert.equal((await view()).accountId, 'a');
  assert.equal((await view({ selection: { ...selected, fastMode: false }, accountId: 'a' })).fastMode, false);
  assert.equal((await view()).fastMode, false);
});
