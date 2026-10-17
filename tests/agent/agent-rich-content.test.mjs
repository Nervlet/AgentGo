import assert from 'node:assert/strict';
import { messageEventData } from '../helpers/agent-fixtures.mjs';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const native = loadEts('entry/src/main/ets/core/agent/AgentState.ets');
const attachments = loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets');
const models = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const { projectAgentConversation: project } = loadEts('entry/src/main/ets/core/workspace/AgentConversationProjection.ets',
  { './TaskAttachment': attachments,
    '../../shared/model/ClockTime': loadEts('entry/src/main/ets/shared/model/ClockTime.ets') });
const { currentWorkbench } = loadEts('tests/fixtures/CurrentWorkbench.fixture.ts',
  { '../../entry/src/main/ets/core/workspace/WorkbenchModels': models });
const onboarding = loadEts('entry/src/main/ets/core/workspace/Onboarding.ets', { './WorkbenchModels': models });
const plain = value => JSON.parse(JSON.stringify(value));
const when = '2026-09-15T10:20:00.000Z';
const image = () => ({ path: '/work/.agentgo/uploads/chart.png', mimeType: 'image/png' });
const diff = extra => ({ path: 'src/app.ts', patch: '--- a/src/app.ts\n+++ b/src/app.ts\n@@ -1 +1 @@\n-old\n+new\n',
  added: 1, removed: 1, truncated: false, ...extra });
const empty = () => ({ sessionId: 'session', cwd: '/work', projectId: 'project', title: 'Task', status: 'idle',
  activeRunId: null, latestSeq: 0, updatedAt: when, messages: [] });
const event = (state, type, data = {}) => ({ sessionId: 'session', runId: 'run', seq: state.latestSeq + 1, type, time: when, data: messageEventData(type, data) });
const step = (state, type, data = {}) => native.applyAgentEvent(state, event(state, type, data));
const start = () => step(empty(), 'run.started', { prompt: 'Explain this screenshot', images: [image()] });

test('terminal failures before assistant output belong to the loaded tail without duplicates or historical overlays', () => {
  const original = currentWorkbench().tasks[0];
  const snapshot = { ...start(), status: 'failed', activeRunId: null, lastError: { code: 'LOCAL_MODEL_ERROR', message: 'HTTP 503' } };
  const before = JSON.stringify(snapshot), projected = project(original, snapshot);
  assert.equal(projected.messages.length, 2); assert.equal(projected.messages[1].error, 'HTTP 503');
  assert.equal(project(projected, snapshot), projected); assert.equal(JSON.stringify(snapshot), before);
  const owned = { ...snapshot, messages: [...snapshot.messages, { id: 'failure', role: 'assistant', text: '', content: [],
    createdAt: when, runId: 'run', status: 'failed', error: 'HTTP 503 provider detail' }] };
  assert.equal(project(original, owned).messages.length, 2, 'a canonical error owns its turn even when the summary differs');
  assert.equal(project(original, { ...snapshot, history: { after: 'newer-page' } }).messages.length, 1);
  assert.equal(project(original, { ...snapshot, status: 'running' }).messages.length, 1);
});
function freeze(value) {
  if (value && typeof value === 'object') { Object.values(value).forEach(freeze); Object.freeze(value); }
  return value;
}
function completed() {
  let state = step(start(), 'tool.completed', { toolCallId: 'edit-1', toolName: 'edit', text: 'Updated src/app.ts', diff: diff(), isError: false });
  state = step(state, 'message.completed', { messageId: 'assistant-1', text: '', content: [
    { type: 'toolCall', toolCallId: 'edit-1', toolName: 'edit', input: '{"path":"src/app.ts"}', status: 'running' }
  ] });
  return step(state, 'run.completed');
}
function storeHarness() {
  let values = new Map();
  let durable = new Map();
  const preferences = {
    async getAll() { return Object.fromEntries(values); },
    async get(key, fallback) { return values.has(key) ? values.get(key) : fallback; },
    async put(key, value) { assert.ok(typeof value !== 'string' || value.length <= 8192); values.set(key, value); },
    async delete(key) { values.delete(key); },
    async flush() { durable = new Map(values); }
  };
  const { WorkbenchStore } = loadEts('entry/src/main/ets/core/storage/WorkbenchStore.ets', {
    '@kit.ArkData': { preferences: { getPreferences: async () => preferences } },
    '../workspace/TaskAttachment': attachments, '../workspace/Onboarding': onboarding,
    '../workspace/WorkbenchModels': models, '../agent/AgentState': native
  });
  return { store: new WorkbenchStore({}), restart() { values = new Map(durable); return new WorkbenchStore({}); } };
}

test('tool diff validation bounds persisted wire data and accepts tools that do not produce a diff', () => {
  assert.equal(native.validAgentToolDiff(undefined), true);
  assert.equal(native.validAgentToolDiff(diff()), true);
  assert.equal(native.validAgentToolDiff(diff({ patch: '', added: 0, removed: 0, truncated: true })), true);
  for (const invalid of [null, diff({ path: '' }), diff({ path: '/bad\u0000path' }), diff({ path: 'x'.repeat(4097) }),
    diff({ patch: 2 }), diff({ patch: 'x'.repeat(65537) }), diff({ added: -1 }), diff({ added: 0.5 }),
    diff({ added: NaN }), diff({ removed: Infinity }), diff({ removed: '1' }), diff({ truncated: undefined }), diff({ truncated: 'false' })]) {
    assert.equal(native.validAgentToolDiff(invalid), false);
  }
  assert.equal(native.validAgentContent([{ type: 'toolCall', toolCallId: 'edit', diff: diff() }]), true);
  assert.equal(native.validAgentContent([{ type: 'toolCall', toolCallId: 'read-tool' }]), true);
  assert.equal(native.validAgentContent([{ type: 'text', text: 'not a tool', diff: diff() }]), false);
  assert.equal(native.validAgentContent([{ type: 'image', mimeType: 'image/png', data: 'YQ==', diff: diff() }]), false);
  const copied = native.copyAgentContent([{ type: 'toolCall', toolCallId: 'edit', diff: diff() }]);
  const cloned = native.copyAgentContent(copied);
  assert.deepEqual(plain(cloned), plain(copied)); assert.notEqual(cloned[0].diff, copied[0].diff);
  cloned[0].diff.patch = 'changed'; assert.notEqual(cloned[0].diff.patch, copied[0].diff.patch);
});

test('image references validate absolute paths and supported MIME types and are copied without shared entries', () => {
  assert.equal(native.validAgentImages(undefined), true); assert.equal(native.validAgentImages([]), true);
  for (const mimeType of ['image/png', 'image/jpeg', 'image/gif', 'image/webp'])
    assert.equal(native.validAgentImages([{ ...image(), mimeType }]), true);
  for (const invalid of [null, {}, [null], [{ ...image(), path: 'chart.png' }], [{ ...image(), path: '/bad\npath' }],
    [{ ...image(), path: '/' + 'x'.repeat(4096) }], [{ ...image(), mimeType: 'image/svg+xml' }],
    [{ ...image(), mimeType: 'text/html' }], Array.from({ length: 11 }, image)])
    assert.equal(native.validAgentImages(invalid), false);
  const original = freeze([image()]), copied = native.copyAgentImages(original);
  assert.deepEqual(plain(copied), plain(original)); assert.notEqual(copied, original); assert.notEqual(copied[0], original[0]);
  copied[0].path = '/changed.png'; assert.equal(original[0].path, image().path);
});

test('tool completion before replay is adopted once with its immutable historical diff and final status', () => {
  const payload = { toolCallId: 'edit-1', toolName: 'edit', text: 'Updated', diff: diff(), isError: false };
  const before = freeze(start());
  const fallback = step(before, 'tool.completed', payload);
  assert.equal(fallback.messages[1].id, 'tool-run-edit-1');
  assert.notEqual(fallback.messages[1].content[0].diff, payload.diff);
  payload.diff.patch = 'caller mutation';
  assert.equal(fallback.messages[1].content[0].diff.patch, diff().patch);
  const stable = freeze(fallback);
  const adopted = step(stable, 'message.completed', { messageId: 'real', text: '', content: [
    { type: 'toolCall', toolCallId: 'edit-1', toolName: 'edit', input: '{"path":"src/app.ts"}', status: 'running' }
  ] });
  assert.equal(adopted.messages.length, 2); assert.equal(adopted.messages[1].id, 'real');
  assert.equal(adopted.messages[1].content[0].status, 'completed');
  assert.deepEqual(plain(adopted.messages[1].content[0].diff), diff());
  assert.notEqual(adopted.messages[1].content[0].diff, stable.messages[1].content[0].diff);
  const replay = event(adopted, 'message.completed', { messageId: 'real', text: '', content: [
    { type: 'toolCall', toolCallId: 'edit-1', toolName: 'edit', diff: diff({ patch: 'stale' }) }
  ] });
  const replayed = native.applyAgentEvent(adopted, replay);
  assert.equal(replayed.messages[1].content[0].diff.patch, diff().patch, 'recorded tool result wins over a replayed message envelope');
  assert.equal(native.applyAgentEvent(replayed, replay), replayed);
  const settled = step(freeze(replayed), 'run.completed');
  assert.deepEqual(plain(settled.messages[1].content[0].diff), diff());
  assert.equal(before.messages.length, 1);
});

test('invalid live diff payloads reject before changing accepted messages or sequence', () => {
  const state = freeze(start());
  for (const payload of [diff({ added: -1 }), diff({ truncated: 'yes' }), diff({ patch: 'x'.repeat(65537) })]) {
    assert.throws(() => step(state, 'tool.completed', { toolCallId: 'edit', diff: payload }), /无效/);
    assert.throws(() => step(state, 'message.completed', { messageId: 'a', text: '', content: [
      { type: 'toolCall', toolCallId: 'edit', diff: payload }
    ] }), /无效/);
  }
  assert.equal(state.latestSeq, 1); assert.equal(state.messages.length, 1);
});

test('run-start and queued user image references survive reduction, replay and conflicts without aliases', () => {
  const payload = { prompt: 'Inspect', images: [image()] };
  let state = step(freeze(empty()), 'run.started', payload);
  assert.notEqual(state.messages[0].images[0], payload.images[0]);
  payload.images[0].path = '/changed.png'; assert.equal(state.messages[0].images[0].path, image().path);
  const queued = { messageId: 'queued-user', text: 'Compare this too', images: [{ path: '/work/two.webp', mimeType: 'image/webp' }] };
  state = step(freeze(state), 'message.user', queued);
  assert.notEqual(state.messages[1].images[0], queued.images[0]);
  const replay = step(freeze(state), 'message.user', plain(queued));
  assert.equal(replay.messages.length, 2);
  assert.throws(() => step(replay, 'message.user', { ...queued, images: [image()] }), /冲突/);
  assert.throws(() => step(replay, 'message.user', { messageId: 'bad', text: 'Inspect', images: [{ path: 'relative', mimeType: 'image/png' }] }), /无效/);
  assert.throws(() => step(empty(), 'run.started', { prompt: 'Inspect', images: [{ path: '/tmp/x', mimeType: 'image/svg+xml' }] }), /无效/);
  const finished = step(freeze(replay), 'run.completed');
  assert.deepEqual(plain(finished.messages.map(message => message.images)), [[image()], queued.images]);
  assert.notEqual(finished.messages[0].images[0], replay.messages[0].images[0]);
  assert.equal(native.validAgentMessage(finished.messages[0]), true);
  assert.equal(native.validAgentMessage({ ...finished.messages[0], images: [{ path: '/tmp/x', mimeType: 'image/svg+xml' }] }), false);
});

test('queue metadata keeps images isolated while preserving transcript identity for session-only updates', () => {
  const original = freeze(start());
  const input = [{ requestId: 'request', runId: 'run', mode: 'followUp', prompt: 'Inspect', status: 'queued', images: [image()] }];
  assert.equal(native.validAgentQueue(input), true);
  const queue = native.copyAgentQueue(input);
  assert.notEqual(queue[0].images[0], input[0].images[0]);
  const next = step(original, 'session.queue', { queue: input });
  assert.equal(next.messages, original.messages); assert.deepEqual(plain(next.queue), input);
  input[0].images[0].path = '/mutated.png'; assert.equal(next.queue[0].images[0].path, image().path);
  assert.equal(native.validAgentQueue([{ ...queue[0], images: [{ path: 'relative', mimeType: 'image/png' }] }]), false);
  assert.throws(() => step(original, 'session.queue', { queue: [{ ...queue[0], images: [{ path: '/tmp/a', mimeType: 'text/plain' }] }] }), /无效/);
});

test('projection detects diff-only or image-only edits but reuses identical snapshot identities', () => {
  const remote = freeze(completed());
  const local = currentWorkbench().tasks[0];
  local.messages = [];
  const projected = project(local, remote);
  assert.deepEqual(plain(projected.messages[0].images), [image()]);
  assert.deepEqual(plain(projected.messages[1].content[0].diff), diff());
  assert.notEqual(projected.messages[0].images[0], remote.messages[0].images[0]);
  assert.notEqual(projected.messages[1].content[0].diff, remote.messages[1].content[0].diff);
  assert.equal(project(freeze(projected), plain(remote)), projected);
  for (const change of [{ patch: diff().patch.replace('+new', '+now') }, { path: 'src/new.ts' }, { added: 2 }, { removed: 0 }, { truncated: true }]) {
    const changed = plain(remote); Object.assign(changed.messages[1].content[0].diff, change);
    const next = project(projected, changed);
    assert.notEqual(next, projected); assert.deepEqual(plain(next.messages[1].content[0].diff), changed.messages[1].content[0].diff);
  }
  for (const change of [{ path: '/work/.agentgo/uploads/table.png' }, { mimeType: 'image/jpeg' }]) {
    const changed = plain(remote); Object.assign(changed.messages[0].images[0], change);
    const next = project(projected, changed); assert.notEqual(next, projected);
    assert.deepEqual(plain(next.messages[0].images), changed.messages[0].images);
  }
});

test('workbench durable save and reload preserve image refs and exact tool diffs without holding mutable callers', async () => {
  const h = storeHarness(), state = currentWorkbench();
  state.tasks[0] = project({ ...state.tasks[0], messages: [] }, completed());
  const expected = plain(state.tasks[0].messages);
  const saved = h.store.save(state);
  state.tasks[0].messages[0].images[0].path = '/caller-mutation.png';
  state.tasks[0].messages[1].content[0].diff.patch = 'caller mutation';
  await saved;
  const restored = await h.restart().load();
  assert.deepEqual(plain(restored.tasks[0].messages), expected);
  assert.equal(restored.tasks[0].messages[0].images[0].mimeType, 'image/png');
  assert.equal(restored.tasks[0].messages[1].content[0].diff.patch, diff().patch);
  await h.store.save(restored);
  assert.deepEqual(plain((await h.restart().load()).tasks[0].messages), expected);
});

test('persisted malformed rich content is refused without replacing previously durable history', async () => {
  const h = storeHarness(), state = currentWorkbench();
  state.tasks[0] = project({ ...state.tasks[0], messages: [] }, completed());
  await h.store.save(state); const expected = plain(state.tasks[0].messages);
  const badDiff = plain(state); badDiff.tasks[0].messages[1].content[0].diff.added = -1;
  await assert.rejects(h.store.save(badDiff), /不完整/);
  const badImage = plain(state); badImage.tasks[0].messages[0].images[0].mimeType = 'image/svg+xml';
  await assert.rejects(h.store.save(badImage), /不完整/);
  assert.deepEqual(plain((await h.restart().load()).tasks[0].messages), expected);
});


test('live native rich-content reduction matches the real remote journal across tool adoption and image queues', async () => {
  const { EventStore } = await import('../../packages/remote/src/event-store.mjs');
  const journal = Object.create(EventStore.prototype), record = journal.emptyRecord('session');
  journal.apply(record, { sessionId: 'session', runId: null, seq: 1, type: 'session.created', time: when,
    data: { cwd: '/work', projectId: 'project', title: 'Task' } });
  let snapshot = plain(record.snapshot);
  const queue = [{ requestId: 'queue-1', runId: 'run', mode: 'followUp', prompt: 'Check screenshot', status: 'queued', images: [image()] }];
  for (const [type, data] of [
    ['run.started', { prompt: 'Inspect screenshot', images: [image()], requestId: 'request', payloadHash: 'hash' }],
    ['tool.started', { toolCallId: 'edit-1', toolName: 'edit', input: { path: 'src/app.ts' } }],
    ['tool.completed', { toolCallId: 'edit-1', toolName: 'edit', text: 'Updated', diff: diff(), isError: false }],
    ['message.completed', { messageId: 'actual-assistant', text: '', content: [{ type: 'toolCall', toolCallId: 'edit-1', toolName: 'edit', input: '{"path":"src/app.ts"}' }] }],
    ['session.queue', { queue }],
    ['message.user', { messageId: 'queue-user', text: 'Check screenshot', images: [image()] }],
    ['session.queue', { queue: [{ ...queue[0], status: 'delivered', messageId: 'queue-user' }] }],
    ['run.completed', {}]
  ]) {
    const frame = event(snapshot, type, data);
    snapshot = native.applyAgentEvent(snapshot, plain(frame)); journal.apply(record, plain(frame));
    assert.deepEqual(plain(snapshot), plain(record.snapshot), type);
    assert.equal(snapshot.messages.every(native.validAgentMessage), true);
  }
});

test('disabling Worktree projects the source directory and preserves message history', () => {
 const workspace={mode:'worktree',sourceCwd:'/work',sourceRoot:'/work',root:'/agentgo/task',branch:'agentgo/task',targetBranch:'main',baseCommit:'a'.repeat(40),autoMerge:true,state:'ready',message:'Ready'};
 const before={...empty(),cwd:'/agentgo/task',workspace};
 const original={...currentWorkbench().tasks[0],directory:'/agentgo/task',projectDirectory:'/work',workspace};
 const off=step(before,'session.workspace',{cwd:'/work',workspaceMode:'current'});
 assert.equal(off.workspace,undefined);assert.equal(off.cwd,'/work');
 const projected=project(original,off);assert.equal(projected.directory,'/work');assert.equal(projected.workspace,undefined);assert.equal(projected.projectDirectory,undefined);
 const alias=project({...original,projectDirectory:'/alias/project'},off);assert.equal(alias.directory,'/alias/project');assert.equal(alias.projectDirectory,undefined);
 assert.throws(()=>step(before,'session.workspace',{cwd:'/work'}));
 assert.throws(()=>step(before,'session.workspace',{workspaceMode:'current'}));
});
