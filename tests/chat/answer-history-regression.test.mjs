import assert from 'node:assert/strict';
import test from 'node:test';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { EventStore } from '../../packages/remote/src/event-store.mjs';
import { createWorkerRun } from '../../packages/remote/src/worker-runtime.mjs';
import { nativeHistory } from '../../packages/remote/tests/native-history-fixture.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
import { conversationPresentation } from '../helpers/conversation-list-model.mjs';

const { mergeAgentHistory, applyAgentEvent, validAgentContent } = loadEts('entry/src/main/ets/core/agent/AgentState.ets');
const { conversationDisplayMessages: display } = conversationPresentation;
const attachments = loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets');
const { projectAgentConversation } = loadEts('entry/src/main/ets/core/workspace/AgentConversationProjection.ets', { './TaskAttachment': attachments,
  '../../shared/model/ClockTime': loadEts('entry/src/main/ets/shared/model/ClockTime.ets') });
const plain = value => JSON.parse(JSON.stringify(value));
const msg = (id, role, runId, type, text, extra = {}) => ({ id: 'pi-' + id, piEntryId: id, role, runId,
  text: type === 'text' ? text : '', content: [{ type, text }], createdAt: '2026-10-02T10:00:00Z', status: 'completed', ...extra });
const snapshot = (messages, extra = {}) => ({ sessionId: 's', cwd: '/work', projectId: 'p', title: 't', status: 'idle', activeRunId: null,
  latestSeq: 10, updatedAt: 'now', history: { total: 4 }, messages, ...extra });
const oldUser = msg('old-user', 'user', 'old-run', 'text', 'Old question');
const oldProcess = msg('old-process', 'assistant', 'old-run', 'thinking', 'Old process');
const user = msg('user', 'user', 'new-run', 'text', 'New question');
const answer = msg('answer', 'assistant', 'new-run', 'text', 'Final answer');
const orphan = { ...oldProcess, id: 'transport-old', piEntryId: undefined, status: 'streaming' };
const shownAnswer = rows => rows.some(row => row.id === answer.id && row.kind === 'message' && row.text === answer.text);

test('Pi nested calls stay inside their parent through checkpoints, queued input and later runs', async t => {
  for (const terminal of ['run.completed', 'run.failed', 'run.stopped']) {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-nested-turn-'));
    t.after(() => fs.rmSync(root, {recursive:true, force:true}));
    const store = new EventStore(root); store.ensure({sessionId:'s', cwd:root});
    let phone = store.snapshot('s');
    store.on('event', event => { phone = applyAgentEvent(phone, plain(event)); });
    const run = store.begin('s', 'first', 'First question', {});
    const native = nativeHistory(store.directory('s'), root, run);
    const userEntry = native.user('First question');
    store.append('s', run, 'message.context', {messageId:'user-' + run, piEntryId:userEntry});
    const nativeMessage = {role:'assistant', content:[{type:'toolCall', id:'root', name:'codemode', arguments:{code:'read'}}], stopReason:'toolUse'};
    const parent = native.assistant(nativeMessage.content);
    const nestedCalls = {complete:true, calls:[{id:'root/1', name:'bash', arguments:{command:'pwd'}, status:'ok'},
      {id:'root/2', name:'bash', arguments:{command:'exit 1'}, status:'error', error:'Exit 1'}]};
    const result = {role:'toolResult', toolCallId:'root', toolName:'codemode', content:[{type:'text',text:'Parent output'}], isError:true, nestedCalls};
    const resultEntry = native.append('message', {message:result});
    const worker = createWorkerRun({runId:run, credential:{apiKey:'fixture-key'}}, message => {
      if (message.type === 'event') store.append('s', run, message.eventType, message.data);
    }, {createRun:async (_config, hooks) => ({dispose(){}, async prompt() {
      const emit = hooks.onEvent;
      emit({type:'message_start', message:nativeMessage}); emit({type:'message_end', message:nativeMessage});
      emit({type:'nervlet_message_entry', entryId:parent, message:nativeMessage});
      for (const call of nestedCalls.calls) {
        emit({type:'tool_execution_start', toolCallId:call.id, parentToolCallId:'root', toolName:call.name, args:call.arguments});
        emit({type:'tool_execution_update', toolCallId:call.id, parentToolCallId:'root', partialResult:{content:[]}});
        emit({type:'tool_execution_end', toolCallId:call.id, parentToolCallId:'root', result:{content:[]}, isError:call.status === 'error'});
      }
      emit({type:'nervlet_message_entry', entryId:resultEntry, message:result});
    }})});
    await worker.run();
    assert.equal(phone.messages.flatMap(message => message.content ?? []).filter(block => block.type === 'toolCall').length, 1);
    assert.match(phone.messages.at(-1).content[0].output, /子步骤 · 2[\s\S]*Exit 1/);
    const queued = native.user('Queued question');
    store.append('s', run, 'message.user', {messageId:'queued', text:'Queued question'});
    store.append('s', run, 'message.context', {messageId:'queued', piEntryId:queued});
    const final = native.assistant([{type:'text',text:'Queued answer'}]);
    store.append('s', run, 'message.completed', {messageId:'final', text:'Queued answer', content:[{type:'text',text:'Queued answer'}], status:'completed'});
    store.append('s', run, 'message.context', {messageId:'final', piEntryId:final});
    const checkpoint = store.snapshot('s');
    store.append('s', null, 'session.history', {messages:checkpoint.messages, history:checkpoint.history});
    assert.equal(display(phone.messages).at(-1).text, 'Queued answer');
    store.append('s', run, terminal, terminal === 'run.failed' ? {code:'TEST',message:'Request failed'} : {});
    const second = store.begin('s', 'second', 'Later question', {});
    native.append('custom', {customType:'agentgo.run', data:{runId:second}});
    const nextUser = native.user('Later question');
    store.append('s', second, 'message.context', {messageId:'user-' + second, piEntryId:nextUser});
    native.assistant([{type:'text',text:'Later answer'}]); store.append('s', second, 'run.completed', {});
    assert.equal(display(phone.messages).at(-1).text, 'Later answer');
    for (const params of [{}, {limit:1}, {after:parent}, {around:parent}]) {
      const page = store.snapshot('s', params);
      assert.equal(page.messages.some(message => message.id.startsWith('tool-')), false);
    }
    const detail = store.detail('s', {detailRef:parent + ':0', field:'output'});
    assert.match(detail.text, /Parent output[\s\S]*完成 · bash[\s\S]*失败 · bash[\s\S]*Exit 1/);
    assert.equal(new EventStore(root).detail('s', {detailRef:parent + ':0', field:'output'}).text, detail.text);
  }
});

test('native nested records supersede cached standalone child rows even when their run was cancelled', t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-nested-cache-'));
  t.after(() => fs.rmSync(root, {recursive:true, force:true}));
  const store = new EventStore(root); store.ensure({sessionId:'s', cwd:root});
  const run = store.begin('s', 'first', 'Question', {}), native = nativeHistory(store.directory('s'), root, run);
  const userEntry = native.user('Question'); store.append('s', run, 'message.context', {messageId:'user-' + run, piEntryId:userEntry});
  native.assistant([{type:'toolCall', id:'root', name:'codemode', arguments:{}}]);
  store.append('s', run, 'tool.completed', {toolCallId:'root/1', toolName:'bash', text:'Failed step', isError:true});
  native.append('message', {message:{role:'toolResult', toolCallId:'root', content:[], isError:true,
    nestedCalls:{complete:true, calls:[{id:'root/1', name:'bash', status:'error', error:'Failed step'}]}}});
  const bytes = fs.readFileSync(native.file);
  store.append('s', run, 'run.stopped', {});
  assert.equal(store.snapshot('s').messages.some(message => message.id.startsWith('tool-')), false);
  assert.deepEqual(fs.readFileSync(native.file), bytes);
});

test('live steps keep the clock time of their start event and pi replays inherit it', () => {
  const base = snapshot([oldUser], { status: 'running', activeRunId: 'run-live' });
  const started = applyAgentEvent(base, { sessionId: 's', runId: 'run-live', seq: 11, time: '2026-10-06T06:32:15.000Z',
    type: 'tool.started', data: { toolCallId: 'read-1', toolName: 'read', input: { path: 'README.md' } } });
  assert.equal(started.messages.at(-1).content[0].startedAt, '2026-10-06T06:32:15.000Z');
  // Pi replays the finished step without its own stamp; the completion merge must keep the live start time.
  const completed = applyAgentEvent(started, { sessionId: 's', runId: 'run-live', seq: 12, time: '2026-10-06T06:33:00.000Z',
    type: 'message.completed', data: { messageId: 'assistant-live', status: 'completed', text: 'done',
      content: [{ type: 'toolCall', toolCallId: 'read-1', toolName: 'read', status: 'completed' }] } });
  const tools = completed.messages.flatMap((message) => message.content ?? []).filter((block) => block.toolCallId === 'read-1');
  assert.equal(tools.length, 1);
  assert.equal(tools[0].startedAt, '2026-10-06T06:32:15.000Z');
  assert.equal(tools[0].status, 'completed');
  assert.ok(validAgentContent(completed.messages.flatMap((message) => message.content ?? [])));
  assert.equal(validAgentContent([{ type: 'toolCall', toolCallId: 't', startedAt: 'x'.repeat(41) }]), false);
});

test('refresh and reconnect discard superseded unanchored old streams inside the authoritative interval, not the answer', () => {
  for (const direction of ['refresh', 'latest']) for (const status of ['streaming', 'completed']) {
    const previous = snapshot([oldUser, { ...orphan, status }, user, answer]);
    const incoming = snapshot([oldUser, oldProcess, user, answer]);
    const before = JSON.stringify(previous);
    const merged = mergeAgentHistory(previous, incoming, direction);
    assert.deepEqual(plain(merged.messages.map(m => m.id)), incoming.messages.map(m => m.id));
    assert.ok(shownAnswer(display(merged.messages)));
    assert.equal(JSON.stringify(previous), before);
    assert.deepEqual(plain(mergeAgentHistory(merged, incoming, direction)), plain(merged), 'repeated checkpoint is idempotent');
  }
});

test('an unmatched active stream stays between its known neighbours until its delayed native anchor arrives', () => {
  const live = { ...orphan, runId: 'old-run', text: 'Partial answer', content: [{ type: 'text', text: 'Partial answer' }] };
  const native = { ...oldProcess, text: 'Partial answer', content: live.content };
  const control = { status: 'running', activeRunId: 'old-run' };
  const queuedUser = { ...user, runId: 'old-run' }, queuedAnswer = { ...answer, runId: 'old-run' };
  const merged = mergeAgentHistory(snapshot([oldUser, live, queuedUser, queuedAnswer], control),
    snapshot([oldUser, native, queuedUser, queuedAnswer], control), 'refresh');
  assert.ok(merged.messages.findIndex(m => m.id === live.id) < merged.messages.findIndex(m => m.id === user.id));
  const linked = applyAgentEvent(merged, { sessionId: 's', runId: 'old-run', seq: 11, time: 'now', type: 'message.context', data: { messageId: live.id, piEntryId: native.piEntryId } });
  assert.deepEqual(plain(linked.messages.map(m => m.id)), [oldUser.id, live.id, user.id, answer.id]);
  assert.equal(linked.messages[1].piEntryId, native.piEntryId);
});

test('partial pages preserve earlier loaded history and genuine uncommitted errors without moving them past newer questions', () => {
  const failed = { ...orphan, id: 'uncommitted-error', status: 'failed', error: 'Persistence failed' };
  const previous = snapshot([oldUser, oldProcess, failed, user, answer]);
  const merged = mergeAgentHistory(previous, snapshot([oldProcess, user, answer], { history: { before: oldProcess.piEntryId, total: 4 } }), 'refresh');
  assert.equal(merged.messages[0], oldUser);
  assert.ok(merged.messages.findIndex(m => m.id === failed.id) < merged.messages.findIndex(m => m.id === user.id));
  assert.equal(merged.messages.find(m => m.id === failed.id).error, failed.error);
  assert.ok(shownAnswer(display(merged.messages)));
});

test('a suffix-only checkpoint cannot delete earlier output whose native counterpart was not loaded', () => {
  const previous = snapshot([oldUser, orphan, user, answer]);
  const incoming = snapshot([user, answer], { history: { before: user.piEntryId, total: 4 } });
  const merged = mergeAgentHistory(previous, incoming, 'refresh');
  assert.deepEqual(plain(merged.messages.map(m => m.id)), previous.messages.map(m => m.id));
  assert.equal(merged.messages[1], orphan); assert.ok(shownAnswer(display(merged.messages)));
});

test('different runs cannot fold a completed answer or reuse another process disclosure ID', () => {
  const thinking = msg('new-thinking', 'assistant', 'new-run', 'thinking', 'New process');
  const rows = display([user, thinking, answer, orphan]);
  assert.ok(shownAnswer(rows));
  const processes = rows.filter(row => row.kind === 'process');
  assert.equal(processes.length, 2);
  assert.equal(new Set(processes.map(row => row.id)).size, 2);
  assert.equal(processes[0].runId, 'new-run'); assert.equal(processes[1].runId, 'old-run');
});

test('only the active run tail is expanded, even with a stale other-run stream at the end', () => {
  const queued = msg('queued', 'user', 'new-run', 'text', 'Follow up');
  const live = msg('live', 'assistant', 'new-run', 'thinking', 'Current process', { status: 'streaming' });
  const rows = display([user, answer, queued, live, orphan], true, 'new-run');
  const active = rows.filter(row => row.kind === 'process' && row.running);
  assert.equal(active.length, 1); assert.equal(active[0].runId, 'new-run'); assert.equal(active[0].id, 'process-' + queued.id);
  assert.ok(shownAnswer(rows));
});

test('new reply tracking ignores stale process entries belonging to an older run', () => {
  const task = { id: 's', scope: 'project', title: 't', titleSource: 'manual', draft: '', status: 'running', messages: [], agentRunId: 'new-run' };
  const projected = projectAgentConversation(task, snapshot([user, answer, orphan]));
  assert.equal(projected.unreadReplyId, 'agent-' + answer.id);
});
