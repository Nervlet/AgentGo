import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const { projectAgentConversation: project } = loadEts('entry/src/main/ets/core/workspace/AgentConversationProjection.ets', {
  './TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets'),
  '../../shared/model/ClockTime': loadEts('entry/src/main/ets/shared/model/ClockTime.ets')
});
const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const management = loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': model });
const message = (id, role, text, status = 'completed') => ({ id, role, text, status, content: [{ type: 'text', text }], runId: 'run-1', createdAt: '2026-09-28T12:00:00Z' });
const snapshot = changes => ({ sessionId: 'task', status: 'idle', activeRunId: null, latestSeq: 1,
  messages: [message('u1', 'user', 'Question'), message('a1', 'assistant', 'Reply')], ...changes });
const task = () => ({ ...model.newGlobalTask(), id: 'task', draft: 'Keep the next draft' });

test('unread answer is recorded only at run completion, including a message.completed arriving before run.completed', () => {
  let current = project(task(), snapshot({ status: 'running', activeRunId: 'run-1' }));
  assert.equal(current.agentRunId, 'run-1'); assert.equal(current.unreadReplyId, undefined);
  const settled = project(current, snapshot());
  assert.equal(settled.unreadReplyId, 'agent-a1'); assert.equal(settled.agentRunId, undefined);
  assert.equal(settled.draft, 'Keep the next draft'); assert.equal(project(settled, snapshot()), settled);
  const read = { ...settled, unreadReplyId: undefined };
  assert.equal(project(read, snapshot()), read);
  assert.equal(project(read, snapshot({ latestSeq: 999, title: 'New title', usage: {} })), read);
});

test('reconnection notices a newly finished answer but never marks an already read answer unread', () => {
  let stored = project(task(), snapshot({ status: 'running', activeRunId: 'run-1',
    messages: [message('u1', 'user', 'Question'), message('a1', 'assistant', 'Partial', 'streaming')] }));
  assert.equal(project(stored, snapshot()).unreadReplyId, 'agent-a1');
  const read = { ...project(task(), snapshot()), unreadReplyId: undefined };
  assert.equal(project(read, snapshot()), read);
  const next = snapshot({ messages: snapshot().messages.concat({ ...message('u2', 'user', 'Next'), runId: 'run-2' },
    { ...message('a2', 'assistant', 'Finished while disconnected'), runId: 'run-2' }) });
  assert.equal(project(read, next).unreadReplyId, 'agent-a2');
});

test('a local restart between final message and run completion keeps enough bookkeeping to find the unseen result', () => {
  const running = project(task(), snapshot({ status: 'running', activeRunId: 'run-1' }));
  const restored = { ...running, status: 'idle' };
  assert.equal(restored.unreadReplyId, undefined);
  assert.equal(project(restored, snapshot()).unreadReplyId, 'agent-a1');
  assert.equal(project(restored, snapshot({ status: 'interrupted' })).unreadReplyId, undefined);
});

test('compaction, usage updates, stopped runs and unchanged earlier turns do not manufacture new replies', () => {
  const read = { ...project(task(), snapshot()), unreadReplyId: undefined };
  const compacting = project(read, snapshot({ status: 'running', activeRunId: 'compact-run' }));
  assert.equal(compacting.unreadReplyId, undefined);
  assert.equal(project(compacting, snapshot()).unreadReplyId, undefined);
  for (const status of ['failed', 'interrupted']) assert.equal(project(compacting, snapshot({ status })).unreadReplyId, undefined);
  const noReply = snapshot({ messages: snapshot().messages.concat({ ...message('u2', 'user', 'No reply yet'), runId: 'run-2' }) });
  assert.equal(project({ ...read, status: 'running', agentRunId: 'run-2' }, noReply).unreadReplyId, undefined);
});

test('only final visible text/images count, never a bare tool, thought, error, or an intermediate answer before a tool', () => {
  for (const content of [[{ type: 'thinking', text: 'Thinking' }], [{ type: 'toolCall', toolCallId: 't', status: 'completed' }],
    [{ type: 'text', text: 'Intermediate' }, { type: 'toolCall', toolCallId: 't', status: 'completed' }],
    [{ type: 'text', text: 'Error', status: 'failed' }]]) {
    const remote = snapshot({ messages: [message('u1', 'user', 'Question'), { ...message('a1', 'assistant', ''), content }] });
    assert.equal(project(task(), remote).unreadReplyId, undefined);
  }
  assert.equal(project(task(), snapshot({ messages: [message('u1', 'user', 'Question'), { ...message('a1', 'assistant', ''), error: 'Failure' }] })).unreadReplyId, undefined);
  const image = { ...message('a1', 'assistant', ''), content: [{ type: 'image', mimeType: 'image/png', data: 'fixture' }] };
  assert.equal(project(task(), snapshot({ messages: [image] })).unreadReplyId, 'agent-a1');
});

test('a newer turn retains the unread previous answer until completion replaces it; removed history cannot leave a dangling marker', () => {
  const first = project(task(), snapshot());
  const nextMessages = snapshot().messages.concat({ ...message('u2', 'user', 'Next'), runId: 'run-2' },
    { ...message('a2', 'assistant', 'Next reply'), runId: 'run-2' });
  const running = project(first, snapshot({ status: 'running', activeRunId: 'run-2', messages: nextMessages }));
  assert.equal(running.unreadReplyId, 'agent-a1');
  const done = project(running, snapshot({ messages: nextMessages })); assert.equal(done.unreadReplyId, 'agent-a2');
  assert.equal(project(done, snapshot({ messages: [] })).unreadReplyId, undefined);
  const copy = management.copyTaskSession(running);
  assert.equal(copy.unreadReplyId, running.unreadReplyId); assert.equal(copy.agentRunId, 'run-2');
  copy.unreadReplyId = undefined; assert.equal(running.unreadReplyId, 'agent-a1');
});
