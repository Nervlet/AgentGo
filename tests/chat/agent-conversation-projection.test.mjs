import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const { projectAgentConversation: project } = loadEts('entry/src/main/ets/features/chat/model/AgentConversationProjection.ets', { '../../../core/workspace/TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets') });
const plain = value => JSON.parse(JSON.stringify(value));
const localMessage = (id, role, text, time = '09:00') => ({ id, role, text, time });
const remoteMessage = (id, role, text, createdAt = '2026-09-13T09:20:30.000Z') =>
  ({ id, role, text, runId: 'run-1', createdAt });
function snapshot(overrides = {}) {
  return { sessionId: 'remote-session', cwd: '/remote/path', projectId: 'remote-project', title: '远端标题',
    status: 'idle', activeRunId: null, latestSeq: 4, updatedAt: '2026-09-13T09:22:00.000Z',
    messages: [remoteMessage('u1', 'user', '检查连接'), remoteMessage('a1', 'assistant', '已经连上')], ...overrides };
}
function task(overrides = {}) {
  return { id: 'task-1', title: '我的会话', hostId: 'host-1', project: '我的项目', projectId: 'project-1',
    locationId: 'location-1', directory: '~/projects/app', agent: 'pi', status: 'idle', draft: '',
    messages: [localMessage('local-start', 'system', '远程环境就绪')],
    reviewed: true, archived: true, ...overrides };
}
const projected = (remote = snapshot(), overrides = {}) => project(task(overrides), remote);
function freezeDeep(value) {
  if (value && typeof value === 'object' && !Object.isFrozen(value)) {
    for (const child of Object.values(value)) freezeDeep(child);
    Object.freeze(value);
  }
  return value;
}

test('projects remote ids and display times while retaining local messages without mutating either input', () => {
  const local = localMessage('local-start', 'system', '已连接');
  const original = freezeDeep(task({ messages: [local] }));
  const remote = freezeDeep(snapshot());
  const next = project(original, remote);
  assert.notStrictEqual(next, original);
  assert.strictEqual(next.messages[0], local);
  assert.deepEqual(plain(next.messages), [local,
    { ...localMessage('agent-u1', 'user', '检查连接', '09:20'), runId: 'run-1' },
    { ...localMessage('agent-a1', 'assistant', '已经连上', '09:20'), runId: 'run-1' }]);
  assert.equal(next.status, 'completed');
  assert.equal(original.messages.length, 1);
  assert.equal(remote.messages[0].id, 'u1');
});

test('equivalent snapshot objects preserve task and messages identity on repeated delivery', () => {
  const remote = snapshot();
  const original = freezeDeep(projected(remote));
  for (let index = 0; index < 3; index++) {
    const next = project(original, structuredClone(remote));
    assert.strictEqual(next, original);
    assert.strictEqual(next.messages, original.messages);
  }
});

test('status changes update only the task and reuse messages, including running and completed states', () => {
  const remote = snapshot();
  let previous = projected(remote);
  for (const [remoteStatus, expected] of [['running', 'running'],
    ['idle', 'completed'], ['error', 'idle']]) {
    const next = project(previous, { ...remote, status: remoteStatus });
    assert.notStrictEqual(next, previous);
    assert.strictEqual(next.messages, previous.messages);
    assert.equal(next.status, expected);
    assert.equal(previous.status === expected, false);
    previous = next;
  }
});

test('a same-length reply edit is real content and cannot be hidden by length-based change detection', () => {
  const remote = snapshot();
  const original = projected(remote);
  const changed = structuredClone(remote);
  changed.messages[1].text = '仍未连上';
  assert.equal(changed.messages[1].text.length, remote.messages[1].text.length);
  const next = project(original, changed);
  assert.notStrictEqual(next, original);
  assert.notStrictEqual(next.messages, original.messages);
  assert.equal(next.messages[2].text, '仍未连上');
  assert.equal(original.messages[2].text, '已经连上');
  assert.strictEqual(next.messages[0], original.messages[0]);
});

test('earlier message corrections are projected even when the final message and total count are unchanged', () => {
  const remote = snapshot({ messages: [remoteMessage('u1', 'user', '检查连接'),
    remoteMessage('a1', 'assistant', '原始答复'), remoteMessage('u2', 'user', '继续检查'),
    remoteMessage('a2', 'assistant', '最后一条保持不变')] });
  const original = projected(remote);
  const changed = structuredClone(remote);
  changed.messages[1].text = '修正答复';
  const next = project(original, changed);
  assert.notStrictEqual(next.messages, original.messages);
  assert.equal(next.messages[2].text, '修正答复');
  assert.equal(next.messages.at(-1).text, original.messages.at(-1).text);
  assert.strictEqual(project(next, structuredClone(changed)), next);
});

test('a role-only correction updates the projected message even when its id and text stay the same', () => {
  const remote = snapshot();
  const original = projected(remote);
  const changed = structuredClone(remote);
  changed.messages[1].role = 'user';
  const next = project(original, changed);
  assert.equal(next.messages[2].role, 'user');
  assert.equal(next.messages[2].text, original.messages[2].text);
  assert.notStrictEqual(next.messages, original.messages);
});

test('a visible timestamp minute correction updates history', () => {
  const remote = snapshot();
  const original = projected(remote);
  const changed = structuredClone(remote);
  changed.messages[1].createdAt = '2026-09-13T09:25:00.000Z';
  const next = project(original, changed);
  assert.equal(next.messages[2].time, '09:25');
  assert.notStrictEqual(next.messages, original.messages);
});

test('hidden timestamp seconds do not churn the displayed conversation', () => {
  const remote = snapshot();
  const original = projected(remote);
  const secondsOnly = structuredClone(remote);
  secondsOnly.messages[1].createdAt = '2026-09-13T09:20:59.999Z';
  assert.strictEqual(project(original, secondsOnly), original);
});

test('remote additions, deletions and ordering follow the snapshot without duplicate or stale remote messages', () => {
  const remote = snapshot();
  const original = projected(remote);
  const added = { ...remote, messages: remote.messages.concat(remoteMessage('a2', 'assistant', '补充内容')) };
  const appended = project(original, added);
  assert.deepEqual(plain(appended.messages.map(message => message.id)), ['local-start', 'agent-u1', 'agent-a1', 'agent-a2']);
  const replaced = project(appended, { ...remote, messages: [added.messages[2], added.messages[0]] });
  assert.deepEqual(plain(replaced.messages.map(message => message.id)), ['local-start', 'agent-a2', 'agent-u1']);
  assert.strictEqual(replaced.messages[0], original.messages[0]);
  const emptied = project(replaced, snapshot({ messages: [] }));
  assert.deepEqual(plain(emptied.messages.map(message => message.id)), ['local-start']);
  assert.equal(emptied.status, 'idle');
});

test('interleaved legacy local messages keep their order and identity when remote history is normalized', () => {
  const remote = snapshot();
  const localA = localMessage('local-a', 'system', '连接信息');
  const localB = localMessage('draft-b', 'user', '本地消息');
  const original = task({ status: 'completed', messages: [localA,
    localMessage('agent-u1', 'user', '检查连接', '09:20'), localB,
    localMessage('agent-a1', 'assistant', '已经连上', '09:20')] });
  const next = project(original, remote);
  assert.notStrictEqual(next, original);
  assert.deepEqual(plain(next.messages.map(message => message.id)), ['local-a', 'draft-b', 'agent-u1', 'agent-a1']);
  assert.strictEqual(next.messages[0], localA);
  assert.strictEqual(next.messages[1], localB);
  assert.strictEqual(project(next, structuredClone(remote)), next);
});

test('accepted prompts clear only the matching draft and preserve newer user input', () => {
  const remote = snapshot();
  const matching = projected(remote, { draft: '  检查连接  ' });
  const accepted = project(matching, remote, '检查连接');
  assert.equal(accepted.draft, '');
  assert.notStrictEqual(accepted, matching);
  assert.strictEqual(accepted.messages, matching.messages);
  assert.equal(matching.draft, '  检查连接  ');
  const newer = projected(remote, { draft: '检查权限' });
  assert.strictEqual(project(newer, remote, '检查连接'), newer);
  assert.equal(newer.draft, '检查权限');
  const unsent = projected(remote, { draft: '  保留草稿  ' });
  assert.strictEqual(project(unsent, remote), unsent);
  assert.strictEqual(project(unsent, remote, ''), unsent);
});

test('replayed acceptance after a draft was cleared is a no-op and whitespace-only drafts remain unsent', () => {
  const remote = snapshot();
  const original = projected(remote);
  assert.strictEqual(project(original, remote, '检查连接'), original);
  const blank = projected(remote, { draft: '   ' });
  assert.strictEqual(project(blank, remote, ''), blank);
});

test('local task metadata survives projection rather than being replaced by remote session metadata', () => {
  const original = task({ agent: 'Codex', reviewed: false, archived: false, pinned: true });
  const next = project(original, snapshot({ status: 'running' }));
  for (const key of ['id', 'title', 'hostId', 'project', 'projectId', 'locationId', 'directory',
    'agent', 'reviewed', 'archived', 'pinned']) assert.equal(next[key], original[key], key);
  const historical = task({ archived: undefined });
  assert.equal(project(historical, snapshot()).archived, undefined);
});

test('transport progress and snapshot bookkeeping without changed conversation data require no task rewrite', () => {
  const remote = snapshot();
  const original = projected(remote);
  const deliveries = [
    { connected: true, status: '已连接', error: '', snapshot: remote },
    { connected: false, status: '重新连接中', error: '连接中断', snapshot: structuredClone(remote) },
    { connected: true, status: '同步完成', error: '', snapshot: { ...structuredClone(remote),
      latestSeq: 99, updatedAt: '2026-09-13T10:00:00.000Z', activeRunId: 'run-next',
      lastError: { code: 'RECONNECTED', message: '已恢复' } } }
  ];
  let writes = 0;
  for (const delivery of deliveries) {
    // Transport UI belongs to its own state; only the snapshot is projected into persisted chat.
    const next = project(original, delivery.snapshot);
    if (next !== original) writes++;
    assert.strictEqual(next.messages, original.messages);
  }
  assert.equal(writes, 0);
  assert.equal('connected' in original, false);
});

test('empty idle snapshots leave an empty conversation stable instead of marking it completed', () => {
  const remote = snapshot({ messages: [] });
  const original = task({ messages: [] });
  assert.strictEqual(project(original, remote), original);
  assert.strictEqual(project(original, structuredClone(remote)).messages, original.messages);
  const running = project(original, { ...remote, status: 'running' });
  assert.equal(running.status, 'running');
  assert.strictEqual(running.messages, original.messages);
});


test('the first prompt names a new conversation while later turns and custom names are preserved', () => {
  const original = task({ title: '新会话', messages: [], draft: '  检查连接  ' });
  const remote = snapshot();
  const next = project(original, remote, '检查连接');
  assert.equal(next.title, '检查连接'); assert.equal(original.title, '新会话');
  const following = { ...remote, messages: remote.messages.concat(remoteMessage('u2', 'user', '继续')) };
  assert.equal(project(next, following).title, '检查连接');
  assert.equal(project(task({ title: '自己命名', messages: [] }), remote).title, '自己命名');
});

test('an acceptance may name the draft before history arrives without changing its identity or newer input', () => {
  const original = task({ title: '新会话', messages: [], draft: '下一条尚未发送' });
  const next = project(original, snapshot({ messages: [] }), '第一行\n第二行');
  assert.equal(next.id, original.id); assert.equal(next.title, '第一行 第二行');
  assert.equal(next.draft, original.draft); assert.strictEqual(next.messages, original.messages);
  const delivered = project(next, snapshot());
  assert.equal(delivered.title, next.title);
});


test('structured-only progress updates the conversation and survives equivalent replay without aliasing remote blocks', () => {
  const remote = snapshot({ messages: [remoteMessage('u1', 'user', 'Inspect'), {
    ...remoteMessage('a1', 'assistant', ''), status: 'completed', content: [
      { type: 'thinking', text: 'Reviewing files' },
      { type: 'toolCall', toolCallId: 'read', toolName: 'read', input: '{"path":"README"}', status: 'running' }
    ]
  }] });
  const original = freezeDeep(projected(remote));
  const changed = structuredClone(remote);
  changed.messages[1].content[1].status = 'completed';
  changed.messages[1].content[1].output = 'Project description';
  const next = project(original, freezeDeep(changed));
  assert.notStrictEqual(next, original);
  assert.equal(next.messages[2].text, original.messages[2].text);
  assert.equal(next.messages[2].content[1].output, 'Project description');
  assert.equal(original.messages[2].content[1].status, 'running');
  assert.notStrictEqual(next.messages[2].content, changed.messages[1].content);
  assert.notStrictEqual(next.messages[2].content[1], changed.messages[1].content[1]);
  assert.strictEqual(project(next, structuredClone(changed)), next);
  const reorderedKeys = structuredClone(changed);
  reorderedKeys.messages[1].content[0] = { text: 'Reviewing files', type: 'thinking' };
  assert.strictEqual(project(next, reorderedKeys), next, 'JSON object key order is not a conversation change');
});

test('run identity, failure and interrupted status changes are visible even when assistant text is unchanged', () => {
  const remote = snapshot();
  const original = projected(remote);
  for (const patch of [{ runId: 'run-corrected' }, { status: 'interrupted' }, { status: 'failed', error: 'Rate limited' }]) {
    const changed = structuredClone(remote);
    Object.assign(changed.messages[1], patch);
    const next = project(original, changed);
    assert.notStrictEqual(next.messages, original.messages);
    for (const [key, value] of Object.entries(patch)) assert.equal(next.messages[2][key], value);
    assert.strictEqual(project(next, structuredClone(changed)), next);
  }
});


test('a delayed source acceptance never clears the local fork preview or its retained original input', () => {
  const file = { id: 'original', name: 'original.txt', size: 1, transferred: 1, status: 'ready', remotePath: '/tmp/original', target: 'host', error: '' };
  const branchFile = { ...file, id: 'preview', name: 'preview.txt', remotePath: '/tmp/preview' };
  const original = freezeDeep(task({ draft: '检查连接', attachments: [branchFile],
    forkDraft: { messageId: 'agent-u1', sourceLabel: 'Source', originalDraft: 'Original unsent draft', originalAttachments: [file] } }));
  const next = project(original, snapshot(), '检查连接');
  assert.equal(next.draft, '检查连接'); assert.strictEqual(next.forkDraft, original.forkDraft);
  assert.equal(next.forkDraft.originalDraft, 'Original unsent draft');
  assert.strictEqual(next.attachments[0], branchFile); assert.strictEqual(next.forkDraft.originalAttachments[0], file);
  assert.strictEqual(project(next, snapshot(), '检查连接'), next);
});

test('an unresolved fork origin survives snapshot updates until context confirmation', () => {
  const original = task({ forkOrigin: { sourceTaskId: 'source', messageId: 'agent-u1', contextReady: false }, draft: 'Edited branch' });
  const next = project(original, snapshot());
  assert.deepEqual(next.forkOrigin, original.forkOrigin); assert.equal(next.draft, 'Edited branch');
});
