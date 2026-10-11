import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const clock = loadEts('entry/src/main/ets/shared/model/ClockTime.ets');
const { projectAgentConversation: project } = loadEts('entry/src/main/ets/core/workspace/AgentConversationProjection.ets', {
  './TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets'),
  '../../shared/model/ClockTime': clock
});
const plain = value => JSON.parse(JSON.stringify(value));
const remoteMessage = (id, role, text) => ({ id, role, text, runId: 'run-1', createdAt: '2026-09-13T09:20:30.000Z',
  ...(role === 'assistant' ? { content: [{ type: 'text', text }], status: 'completed' } : {}) });
function snapshot(overrides = {}) {
  return { sessionId: 'remote-session', cwd: '/remote/path', projectId: 'remote-project', title: '远端标题',
    status: 'idle', activeRunId: null, latestSeq: 4, updatedAt: '2026-09-13T09:22:00.000Z',
    messages: [remoteMessage('u1', 'user', '检查连接'), remoteMessage('a1', 'assistant', '已经连上')], ...overrides };
}
function task(overrides = {}) {
  return { id: 'task-1', scope: 'project', title: '我的会话', titleSource: 'manual', titleRevision: 0,
    hostId: 'host-1', project: '我的项目', projectId: 'project-1', locationId: 'location-1', directory: '~/projects/app',
    agent: 'pi', status: 'idle', draft: '', messages: [], reviewed: true, archived: true, ...overrides };
}
function freeze(value) {
  if (value && typeof value === 'object' && !Object.isFrozen(value)) {
    Object.values(value).forEach(freeze); Object.freeze(value);
  }
  return value;
}
const projected = remote => project(task(), remote ?? snapshot());

test('authoritative history projects IDs, content and display times without mutating either input', () => {
  const original = freeze(task()), remote = freeze(snapshot());
  const next = project(original, remote);
  assert.deepEqual(plain(next.messages), remote.messages.map(message => ({
    id: 'agent-' + message.id, role: message.role, text: message.text, time: clock.localClockTime(message.createdAt), runId: message.runId,
    ...(message.content ? { content: message.content, status: message.status } : {})
  })));
  assert.notEqual(next.messages[1].content, remote.messages[1].content);
  assert.equal(next.lastMessageAt, Math.floor(Date.parse(remote.messages[1].createdAt) / 60000) * 60000);
  assert.equal(next.status, 'completed'); assert.equal(original.messages.length, 0);
});

test('the newest projected message decides the recent-session stamp and survives an unchanged replay', () => {
  const remote = snapshot(), original = freeze(projected(remote)), later = structuredClone(remote);
  later.messages.push({ ...remote.messages[1], id: 'a2', text: '补充', content: [{ type: 'text', text: '补充' }],
    createdAt: '2026-09-13T10:05:41.250Z' });
  const next = project(original, freeze(later));
  assert.equal(next.lastMessageAt, Date.parse('2026-09-13T10:05:00.000Z'));
  assert.equal(project(next, structuredClone(later)), next);
  assert.equal(project(original, remote).lastMessageAt, original.lastMessageAt);
});

test('equivalent snapshots preserve task and message identity on repeated delivery', () => {
  const remote = snapshot(), original = freeze(projected(remote));
  for (let i = 0; i < 3; i++) assert.equal(project(original, structuredClone(remote)), original);
});

test('status-only transitions reuse messages and never invent a new user turn', () => {
  const remote = snapshot(); let previous = projected(remote);
  for (const [status, expected] of [['running', 'running'], ['idle', 'completed'], ['failed', 'idle']]) {
    const next = project(previous, { ...remote, status });
    assert.notEqual(next, previous); assert.equal(next.messages, previous.messages); assert.equal(next.status, expected);
    previous = next;
  }
});

for (const correction of ['text', 'role', 'minute', 'run', 'failure', 'interrupted']) {
  test(correction + ' corrections update an earlier reply even when the final message and count are unchanged', () => {
    const remote = snapshot({ messages: snapshot().messages.concat(remoteMessage('u2', 'user', '继续'), remoteMessage('a2', 'assistant', '最后答复')) });
    const original = freeze(projected(remote)), changed = structuredClone(remote), reply = changed.messages[1];
    if (correction === 'text') { reply.text = '仍未连上'; reply.content[0].text = reply.text; }
    if (correction === 'role') { reply.role = 'user'; delete reply.content; delete reply.status; }
    if (correction === 'minute') reply.createdAt = '2026-09-13T09:25:00.000Z';
    if (correction === 'run') reply.runId = 'corrected-run';
    if (correction === 'failure') { reply.status = 'failed'; reply.error = 'Rate limited'; }
    if (correction === 'interrupted') reply.status = 'interrupted';
    const next = project(original, freeze(changed));
    assert.notEqual(next.messages, original.messages);
    assert.equal(next.messages[1].text, reply.text); assert.equal(next.messages[1].role, reply.role);
    assert.equal(next.messages[1].time, clock.localClockTime(reply.createdAt)); assert.equal(next.messages[1].runId, reply.runId);
    assert.equal(next.messages[1].status, reply.status); assert.equal(next.messages[1].error, reply.error);
    assert.equal(next.messages.at(-1).text, original.messages.at(-1).text);
    assert.equal(project(next, structuredClone(changed)), next);
  });
}

test('live step stamps survive the projection and still rebuild the persisted message when they change', () => {
  const remote = snapshot();
  remote.messages[1] = { ...remote.messages[1], text: '', content: [
    { type: 'toolCall', toolCallId: 'read-1', toolName: 'read', status: 'running', startedAt: '2026-09-13T09:21:00.000Z' }] };
  const original = freeze(projected(remote));
  assert.equal(original.messages[1].content[0].startedAt, '2026-09-13T09:21:00.000Z');
  const completed = structuredClone(remote);
  completed.messages[1].content[0].status = 'completed';
  completed.messages[1].content[0].startedAt = '2026-09-13T09:20:00.000Z';
  const next = project(original, freeze(completed));
  assert.equal(next.messages[1].content[0].startedAt, '2026-09-13T09:20:00.000Z');
  assert.equal(next.messages[1].content[0].status, 'completed');
  assert.equal(project(next, structuredClone(completed)), next);
  assert.equal(original.messages[1].content[0].startedAt, '2026-09-13T09:21:00.000Z');
});

test('hidden timestamp seconds and unrelated transport bookkeeping do not churn persisted history', () => {
  const remote = snapshot(), original = projected(remote), seconds = structuredClone(remote);
  seconds.messages[1].createdAt = '2026-09-13T09:20:59.999Z';
  for (const next of [seconds, { ...remote, latestSeq: 99, updatedAt: '2026-09-13T10:00:00Z', title: 'Other title',
    lastError: { code: 'RECONNECTED', message: '已恢复' } }]) assert.equal(project(original, next), original);
});

test('additions, deletions and ordering follow the snapshot without retaining obsolete local messages', () => {
  const original = projected(), remote = snapshot();
  const appended = project(original, { ...remote, messages: remote.messages.concat(remoteMessage('a2', 'assistant', '补充')) });
  assert.deepEqual(plain(appended.messages.map(message => message.id)), ['agent-u1', 'agent-a1', 'agent-a2']);
  const replaced = project(appended, { ...remote, messages: [remote.messages[1], remote.messages[0]] });
  assert.deepEqual(plain(replaced.messages.map(message => message.id)), ['agent-a1', 'agent-u1']);
  const emptied = project(replaced, snapshot({ messages: [] }));
  assert.deepEqual(plain(emptied.messages), []); assert.equal(emptied.status, 'idle');
  assert.equal(project(emptied, snapshot({ messages: [] })), emptied);
});

test('accepted prompts clear only matching drafts, never newer input or whitespace-only unsent drafts', () => {
  const remote = snapshot(), matching = project(task({ draft: '  检查连接  ' }), remote);
  const accepted = project(matching, remote, '检查连接');
  assert.equal(accepted.draft, ''); assert.equal(matching.draft, '  检查连接  ');
  assert.equal(accepted.messages, matching.messages); assert.equal(project(accepted, remote, '检查连接'), accepted);
  for (const draft of ['下一条', '   ']) {
    const original = project(task({ draft }), remote);
    assert.equal(project(original, remote, '检查连接'), original);
    assert.equal(project(original, remote, ''), original);
  }
});

test('local routing, naming and organization metadata is not replaced by remote metadata', () => {
  const original = task({ reviewed: false, archived: false, pinned: true }), next = project(original, snapshot());
  for (const key of ['id', 'scope', 'title', 'titleSource', 'titleRevision', 'hostId', 'project', 'projectId',
    'locationId', 'directory', 'agent', 'reviewed', 'archived', 'pinned']) assert.equal(next[key], original[key], key);
});

test('empty snapshots keep an empty conversation stable rather than marking it completed', () => {
  const original = task(), remote = snapshot({ messages: [] });
  assert.equal(project(original, remote), original);
  const running = project(original, { ...remote, status: 'running' });
  assert.equal(running.status, 'running'); assert.equal(running.messages, original.messages);
});

test('explicit placeholder provenance permits first-prompt naming, manual names always win', () => {
  const original = task({ title: '新会话', titleSource: 'placeholder', draft: '检查连接' }), remote = snapshot();
  const next = project(original, remote, '检查连接');
  assert.equal(next.title, '检查连接'); assert.equal(next.titleSource, 'fallback'); assert.equal(original.title, '新会话');
  assert.equal(project(next, { ...remote, messages: remote.messages.concat(remoteMessage('u2', 'user', '继续')) }).title, next.title);
  for (const title of ['自己命名', '新会话']) assert.equal(project(task({ title }), remote).title, title);
});

test('acceptance can name a placeholder before history arrives without clearing newer input', () => {
  const original = task({ title: '新会话', titleSource: 'placeholder', draft: '下一条' });
  const next = project(original, snapshot({ messages: [] }), '第一行\n第二行');
  assert.equal(next.id, original.id); assert.equal(next.title, '第一行 第二行');
  assert.equal(next.draft, original.draft); assert.equal(next.messages, original.messages);
  assert.equal(project(next, snapshot()).title, next.title);
});

test('structured-only tool progress preserves equivalent replay without aliasing remote blocks', () => {
  const remote = snapshot(); remote.messages[1] = { ...remote.messages[1], text: '', content: [
    { type: 'thinking', text: 'Reviewing files' }, { type: 'toolCall', toolCallId: 'read', toolName: 'read', status: 'running' }
  ] };
  const original = freeze(projected(remote)), changed = structuredClone(remote);
  changed.messages[1].content[1].status = 'completed'; changed.messages[1].content[1].output = 'Description';
  const next = project(original, freeze(changed));
  assert.equal(next.messages[1].content[1].output, 'Description'); assert.equal(original.messages[1].content[1].status, 'running');
  assert.notEqual(next.messages[1].content[1], changed.messages[1].content[1]);
  assert.equal(project(next, structuredClone(changed)), next);
  const reordered = structuredClone(changed); reordered.messages[1].content[0] = { text: 'Reviewing files', type: 'thinking' };
  assert.equal(project(next, reordered), next);
});

test('delayed source acceptance retains fork preview, original attachments and unresolved fork identity', () => {
  const file = { id: 'original', name: 'original.txt', size: 1, transferred: 1, status: 'ready', remotePath: '/tmp/original', target: 'host', error: '' };
  const branchFile = { ...file, id: 'preview' };
  const original = freeze(task({ draft: '检查连接', attachments: [branchFile],
    forkDraft: { messageId: 'agent-u1', sourceLabel: 'Source', originalDraft: 'Unsent', originalAttachments: [file] },
    forkOrigin: { sourceTaskId: 'source', messageId: 'agent-u1', contextReady: false } }));
  const next = project(original, snapshot(), '检查连接');
  assert.equal(next.draft, original.draft); assert.equal(next.forkDraft, original.forkDraft);
  assert.equal(next.forkOrigin, original.forkOrigin); assert.equal(next.attachments[0], branchFile);
  assert.equal(next.forkDraft.originalAttachments[0], file); assert.equal(project(next, snapshot(), '检查连接'), next);
});

test('reading an old native page neither announces its old answer nor acknowledges an off-page unread reply',()=>{
 const old=snapshot({history:{after:'old',total:100}});
 const original=task({unreadReplyId:'agent-pi-recent',messages:[]});
 assert.equal(project(original,old).unreadReplyId,'agent-pi-recent');
 assert.equal(project(task(),old).unreadReplyId,undefined);
});

test('isolated workspace changes the tool directory but preserves project identity, drafts and archive state', () => {
  const workspace = {mode:'worktree',sourceCwd:'/remote/path',sourceRoot:'/remote/path',root:'/agentgo/task',branch:'agentgo/task',targetBranch:'main',baseCommit:'a'.repeat(40),autoMerge:true,state:'attention',message:'Needs a decision',receipt:{secret:'private'}};
  const original = task({draft:'Keep my draft',archived:true});
  const next = project(original,snapshot({cwd:'/agentgo/task',workspace}));
  assert.equal(next.directory,'/agentgo/task');assert.equal(next.projectDirectory,'~/projects/app');
  assert.equal(next.projectId,original.projectId);assert.equal(next.draft,original.draft);assert.equal(next.archived,true);
  assert.equal(next.workspace.receipt,undefined);assert.equal(next.status,'waiting');
  const updated = project(next,snapshot({cwd:'/agentgo/task',workspace:{...workspace,state:'merged'}}));
  assert.equal(updated.projectDirectory,'~/projects/app');assert.equal(updated.status,'completed');
});
