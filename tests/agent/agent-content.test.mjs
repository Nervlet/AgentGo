import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const { applyAgentEvent: apply, validAgentMessage } = loadEts('entry/src/main/ets/core/agent/AgentState.ets');
const plain = value => JSON.parse(JSON.stringify(value));
const when = '2026-09-14T10:00:00.000Z';
const empty = () => ({ sessionId: 'session', cwd: '/work', projectId: 'project', title: 'Task',
  status: 'idle', activeRunId: null, latestSeq: 0, updatedAt: when, messages: [] });
const event = (state, type, data = {}) => ({ sessionId: 'session', runId: 'run', seq: state.latestSeq + 1, type, time: when, data });
const step = (state, type, data = {}) => apply(state, event(state, type, data));
const start = () => step(empty(), 'run.started', { prompt: 'Inspect project' });
function freeze(value) {
  if (value && typeof value === 'object') { Object.values(value).forEach(freeze); Object.freeze(value); }
  return value;
}

test('reasoning, text and tool results retain their own identities through streaming, completion and replay', () => {
  const started = freeze(start());
  let state = step(started, 'message.delta', { messageId: 'a', contentIndex: 0, contentType: 'thinking', delta: 'Inspecting' });
  assert.equal(state.messages[1].text, '');
  const thinking = freeze(state);
  state = step(thinking, 'message.delta', { messageId: 'a', contentIndex: 0, contentType: 'thinking', delta: ' files' });
  state = step(state, 'message.delta', { messageId: 'a', contentIndex: 1, contentType: 'text', delta: 'I will read the configuration.' });
  assert.equal(thinking.messages[1].content[0].text, 'Inspecting');
  assert.equal(state.messages[1].text, 'I will read the configuration.');
  state = step(state, 'message.completed', { messageId: 'a', text: 'I will read the configuration.', content: [
    { type: 'thinking', text: 'Inspecting files' }, { type: 'text', text: 'I will read the configuration.' },
    { type: 'toolCall', toolCallId: 'read-1', toolName: 'read', input: '{"path":"config.json"}' }
  ] });
  const beforeTool = freeze(state);
  state = step(state, 'tool.started', { toolCallId: 'read-1', toolName: 'read', input: { path: 'config.json' } });
  state = step(state, 'tool.output', { toolCallId: 'read-1', toolName: 'read', text: 'partial' });
  const completed = event(state, 'tool.completed', { toolCallId: 'read-1', toolName: 'read', text: '{"ready":true}', isError: false });
  state = apply(state, completed);
  assert.equal(apply(state, completed), state, 'replayed events must be identity-preserving no-ops');
  assert.equal(beforeTool.messages[1].content[2].output, undefined);
  assert.equal(state.messages.length, 2, 'tool progress belongs to the existing assistant message');
  assert.equal(state.messages[1].content[2].status, 'completed');
  state = step(state, 'message.completed', { messageId: 'a', text: 'I will read the configuration.', content: [
    { type: 'thinking', text: 'Inspecting files' }, { type: 'text', text: 'I will read the configuration.' },
    { type: 'toolCall', toolCallId: 'read-1', toolName: 'read', input: '{"path":"config.json"}', status: 'running' }
  ] });
  assert.equal(state.messages[1].content[2].status, 'completed', 'message replacement cannot revive a finished tool');
  assert.equal(state.messages[1].content[2].output, '{"ready":true}');
  state = step(state, 'message.completed', { messageId: 'final', text: 'Configuration is ready.', content: [{ type: 'text', text: 'Configuration is ready.' }] });
  state = step(state, 'run.completed');
  assert.equal(state.messages.at(-1).text, 'Configuration is ready.');
  assert.equal(state.messages[1].runId, state.messages.at(-1).runId);
  assert.equal(state.status, 'idle');
});

test('tool results delivered before message replay are adopted without duplicate process entries', () => {
  let state = step(start(), 'tool.completed', { toolCallId: 'check', toolName: 'bash', text: 'permission denied', isError: true });
  assert.equal(state.messages[1].id, 'tool-run-check');
  state = step(state, 'message.completed', { messageId: 'real-assistant', text: '', content: [
    { type: 'toolCall', toolCallId: 'check', toolName: 'bash', input: '{"command":"pwd"}' }
  ] });
  assert.equal(state.messages.length, 2);
  assert.equal(state.messages[1].id, 'real-assistant');
  assert.equal(state.messages[1].content[0].status, 'failed');
  assert.equal(state.messages[1].content[0].output, 'permission denied');
  state = step(state, 'run.completed');
  assert.equal(state.messages[1].content[0].status, 'failed');
});

test('completed empty assistant records do not accumulate between visible replies', () => {
  let state = step(start(), 'message.completed', { messageId: 'intro', text: 'Checking.' });
  for (let index = 0; index < 26; index++) state = step(state, 'message.completed', { messageId: 'empty-' + index, text: '', content: [] });
  state = step(state, 'message.completed', { messageId: 'reasoning', text: '', content: [{ type: 'thinking', text: 'Found the cause' }] });
  state = step(state, 'message.completed', { messageId: 'error', text: '', status: 'failed', error: 'Model unavailable', content: [] });
  assert.deepEqual(plain(state.messages.map(message => message.id)), ['user-run', 'intro', 'reasoning', 'error']);
});

for (const [type, messageStatus, toolStatus] of [
  ['run.completed', 'completed', 'interrupted'], ['run.stopped', 'interrupted', 'interrupted'],
  ['run.interrupted', 'interrupted', 'interrupted'], ['run.failed', 'failed', 'failed']
]) test(type + ' settles pending content without fabricating a successful tool result', () => {
  let state = step(start(), 'message.delta', { messageId: 'partial', contentIndex: 0, contentType: 'thinking', delta: 'Still checking' });
  state = step(state, 'tool.started', { toolCallId: 'slow', toolName: 'bash', input: { command: 'pwd' } });
  state = step(state, 'tool.completed', { toolCallId: 'done', toolName: 'read', text: 'read result', isError: false });
  const previous = freeze(state);
  state = step(previous, type, { message: 'Connection lost' });
  assert.equal(state.messages[1].status, messageStatus);
  assert.equal(state.messages[2].content[0].status, toolStatus);
  assert.equal(state.messages[3].content[0].status, 'completed');
  assert.equal(previous.messages[2].content[0].status, 'running');
  assert.equal(state.activeRunId, null);
});

test('invalid block payloads and indexes are rejected without mutating accepted history', () => {
  const state = freeze(start());
  for (const data of [
    { messageId: 'a', text: '', content: [{ type: 'text', text: 42 }] },
    { messageId: 'a', text: '', content: [{ type: 'toolCall', toolCallId: '' }] },
    { messageId: 'a', text: '', content: [{ type: 'text', text: 'valid' }], status: 'made-up' },
    { messageId: 'a', text: '', content: [{ type: 'thinking', text: 'ok' }], error: {} },
    { messageId: 'a', delta: 'x', contentIndex: -1 }, { messageId: 'a', delta: 'x', contentIndex: 1024 },
    { messageId: 'a', delta: 'x', contentType: 'toolCall' }
  ]) assert.throws(() => step(state, 'delta' in data ? 'message.delta' : 'message.completed', data), /无效/);
  assert.equal(state.latestSeq, 1); assert.equal(state.messages.length, 1);
  const legacy = { id: 'legacy', role: 'assistant', text: 'Legacy answer', runId: 'old', createdAt: when };
  assert.equal(validAgentMessage(legacy), true);
  assert.equal(validAgentMessage({ ...legacy, content: [{ type: 'thinking', text: 12 }] }), false);
});


test('native live reduction matches remote journal replay event by event across old and structured wire formats', async () => {
  const { EventStore } = await import('../../packages/remote/src/event-store.mjs');
  const store = Object.create(EventStore.prototype);
  const scenarios = [
    [
      ['message.delta', { messageId: 'empty', delta: '' }],
      ['message.delta', { messageId: 'a', delta: 'legacy' }],
      ['message.delta', { messageId: 'a', contentIndex: 1, contentType: 'thinking', delta: 'plan' }],
      ['message.delta', { messageId: 'a', delta: ' text' }],
      ['message.completed', { messageId: 'a', text: 'legacy text', content: [
        { type: 'text', text: 'legacy text' }, { type: 'thinking', text: 'plan' },
        { type: 'toolCall', toolCallId: 'read', toolName: 'read', input: '{"path":"config"}' }
      ] }],
      ['tool.started', { toolCallId: 'read', toolName: 'read', input: { path: 'config' } }],
      ['tool.output', { toolCallId: 'read', text: 'preview without repeated tool name' }],
      ['tool.completed', { toolCallId: 'read', text: 'ready', isError: false }],
      ['tool.started', { toolCallId: 'read', toolName: 'read', input: { path: 'config' } }],
      ['message.completed', { messageId: 'a', text: 'corrected legacy text' }],
      ['message.completed', { messageId: 'a', text: 'final', content: [{ type: 'text', text: 'final' }] }],
      ['run.completed', {}]
    ],
    [
      ['tool.output', { toolCallId: 'late', text: 'result before tool envelope' }],
      ['tool.started', { toolCallId: 'late', toolName: 'bash', input: 'already serialized' }],
      ['tool.completed', { toolCallId: 'late', toolName: 'bash', text: 'permission denied', isError: true }],
      ['message.completed', { messageId: 'a', text: '', content: [{ type: 'toolCall', toolCallId: 'late', toolName: 'bash' }] }],
      ['message.completed', { messageId: 'blank', text: '', content: [] }],
      ['message.completed', { messageId: 'legacy', text: 'fallback text', content: [] }],
      ['run.completed', {}]
    ],
    [
      ['message.delta', { messageId: 'thinking', contentType: 'thinking', delta: 'Still reasoning' }],
      ['tool.started', { toolCallId: 'long', toolName: 'bash', input: { command: 'x'.repeat(9000) } }],
      ['tool.output', { toolCallId: 'long', text: 'x'.repeat(17000) }],
      ['run.failed', { code: 'MODEL_ERROR', message: 'Model disconnected' }]
    ],
    [
      ['message.delta', { messageId: 'blank', delta: '   ' }],
      ['tool.started', { toolCallId: 'pending', toolName: 'bash' }],
      ['run.stopped', {}]
    ]
  ];
  for (const steps of scenarios) {
    const record = store.emptyRecord('session');
    store.apply(record, { sessionId: 'session', runId: null, seq: 1, type: 'session.created', time: when,
      data: { cwd: '/work', projectId: 'project', title: 'Task' } });
    let native = structuredClone(record.snapshot);
    for (const [type, data] of [['run.started', { prompt: 'Inspect project', requestId: 'request', payloadHash: 'hash' }], ...steps]) {
      const frame = event(native, type, data);
      native = apply(native, structuredClone(frame));
      store.apply(record, structuredClone(frame));
      assert.deepEqual(plain(native), plain(record.snapshot), type + ': ' + JSON.stringify(data).slice(0, 120));
      assert.equal(native.messages.every(validAgentMessage), true, 'remote snapshot must be accepted by native validation');
    }
  }
});


test('provider tool IDs reused across user turns keep globally unique fallback messages and matching remote snapshots', async () => {
  const { EventStore } = await import('../../packages/remote/src/event-store.mjs');
  const store = Object.create(EventStore.prototype), record = store.emptyRecord('session');
  store.apply(record, { sessionId: 'session', runId: null, seq: 1, type: 'session.created', time: when,
    data: { cwd: '/work', projectId: 'project', title: 'Task' } });
  let native = structuredClone(record.snapshot);
  for (const runId of ['first-run', 'second-run']) {
    for (const [type, data] of [
      ['run.started', { prompt: runId, requestId: runId, payloadHash: runId }],
      ['tool.started', { toolCallId: 'call_0', toolName: 'bash', input: { command: runId } }],
      ['tool.completed', { toolCallId: 'call_0', text: runId + ' output', isError: false }],
      ['run.completed', {}]
    ]) {
      const frame = { ...event(native, type, data), runId };
      native = apply(native, structuredClone(frame)); store.apply(record, structuredClone(frame));
      assert.deepEqual(plain(native), plain(record.snapshot), type + ' in ' + runId);
      assert.equal(new Set(native.messages.map(message => message.id)).size, native.messages.length);
      assert.equal(native.messages.every(validAgentMessage), true);
    }
  }
  const tools = native.messages.filter(message => message.content?.some(block => block.type === 'toolCall'));
  assert.deepEqual(plain(tools.map(message => message.id)), ['tool-first-run-call_0', 'tool-second-run-call_0']);
  assert.deepEqual(plain(tools.map(message => message.content[0].output)), ['first-run output', 'second-run output']);
});

test('resuming a legacy synthetic tool message adopts its result without leaving the old fallback behind', () => {
  let state = start();
  state.messages.push({ id: 'tool-call_0', role: 'assistant', text: '', runId: 'run', createdAt: when,
    status: 'completed', content: [{ type: 'toolCall', toolCallId: 'call_0', toolName: 'read',
      input: '{"path":"README"}', status: 'completed', output: 'Legacy result' }] });
  state = freeze(state);
  const next = step(state, 'message.completed', { messageId: 'real-assistant', text: '', content: [
    { type: 'toolCall', toolCallId: 'call_0', toolName: 'read' }
  ] });
  assert.equal(next.messages.length, 2);
  assert.equal(next.messages[1].id, 'real-assistant');
  assert.equal(next.messages[1].content[0].output, 'Legacy result');
  assert.equal(next.messages[1].content[0].status, 'completed');
  assert.equal(state.messages[1].id, 'tool-call_0');
});
