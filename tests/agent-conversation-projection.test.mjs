import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from './helpers/ets-loader.mjs';

const { projectAgentConversation: project } = loadEts('entry/src/main/ets/model/AgentConversationProjection.ets');
const plain = value => JSON.parse(JSON.stringify(value));
const localMessage = (id, role, text, time = '09:00') => ({ id, role, text, time });
const remoteMessage = (id, role, text, createdAt = '2026-09-13T09:20:30.000Z') =>
  ({ id, role, text, runId: 'run-1', createdAt });
const approval = id => ({ approvalId: id, runId: 'run-1', toolCallId: 'tool-1',
  toolName: 'bash', input: { command: 'npm test' }, createdAt: '2026-09-13T09:21:00.000Z' });
function snapshot(overrides = {}) {
  return { sessionId: 'remote-session', cwd: '/remote/path', projectId: 'remote-project', title: '远端标题',
    status: 'idle', activeRunId: null, latestSeq: 4, updatedAt: '2026-09-13T09:22:00.000Z',
    messages: [remoteMessage('u1', 'user', '检查连接'), remoteMessage('a1', 'assistant', '已经连上')],
    approvals: [], ...overrides };
}
function task(overrides = {}) {
  return { id: 'task-1', title: '我的会话', hostId: 'host-1', project: '我的项目', projectId: 'project-1',
    locationId: 'location-1', directory: '~/projects/app', agent: 'pi', status: 'idle', draft: '',
    messages: [localMessage('local-start', 'system', '远程环境就绪')], approval: 'none',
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
    localMessage('agent-u1', 'user', '检查连接', '09:20'),
    localMessage('agent-a1', 'assistant', '已经连上', '09:20')]);
  assert.equal(next.status, 'completed');
  assert.equal(next.approval, 'none');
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

test('status changes update only the task and reuse messages, including running and approval waiting states', () => {
  const remote = snapshot();
  let previous = projected(remote);
  for (const [remoteStatus, expected] of [['running', 'running'], ['waiting_approval', 'waiting'],
    ['idle', 'completed'], ['error', 'idle']]) {
    const next = project(previous, { ...remote, status: remoteStatus });
    assert.notStrictEqual(next, previous);
    assert.strictEqual(next.messages, previous.messages);
    assert.equal(next.status, expected);
    assert.equal(previous.status === expected, false);
    previous = next;
  }
});

test('approval presence changes preserve messages and replacing an already pending approval does not rewrite the task', () => {
  const remote = snapshot();
  const original = projected(remote);
  const waiting = project(original, { ...remote, approvals: [approval('approval-1')] });
  assert.notStrictEqual(waiting, original);
  assert.strictEqual(waiting.messages, original.messages);
  assert.equal(waiting.approval, 'pending');
  assert.strictEqual(project(waiting, { ...remote, approvals: [approval('approval-2')] }), waiting);
  const cleared = project(waiting, remote);
  assert.equal(cleared.approval, 'none');
  assert.strictEqual(cleared.messages, original.messages);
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
  const original = task({ agent: 'Codex', reviewed: false, archived: false });
  const next = project(original, snapshot({ status: 'running' }));
  for (const key of ['id', 'title', 'hostId', 'project', 'projectId', 'locationId', 'directory',
    'agent', 'reviewed', 'archived']) assert.equal(next[key], original[key], key);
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
