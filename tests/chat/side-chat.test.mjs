import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
import { harness, task, plain } from '../helpers/conversation-pane-harness.mjs';
import { harness as workbench, settleCommands } from '../helpers/workbench-harness.mjs';

const { SideChatFlow, sideChatCommand } = loadEts('entry/src/main/ets/features/chat/model/SideChat.ets');

test('/btw and /side are explicit leading commands, not substrings or other slash commands', () => {
  for (const command of ['/btw', '/side', ' /btw  ']) assert.equal(sideChatCommand(command), '');
  assert.equal(sideChatCommand('/side\nWhy?'), 'Why?');
  for (const draft of ['Is /btw supported?', '/btw:save', '/sideways', '\`/btw\`']) assert.equal(sideChatCommand(draft), undefined);
});

test('side chat asks independently of normal composer, even when the main agent is running', () => {
  const { pane, calls } = harness();
  pane.task = { ...task(), draft: '/btw why?' };
  pane.agentRunning = true;
  pane.agentBusy = true;
  pane.onSideChat = fromComposer => calls.side = fromComposer;
  pane.onEnqueue = () => assert.fail('side question must never reach queue');
  pane.onSend = () => assert.fail('side question must never reach main send');
  assert.equal(pane.primaryCanSend(), true);
  pane.send();
  assert.equal(calls.side, true);
  pane.composerComposing = true;
  calls.side = undefined;
  pane.send();
  assert.equal(calls.side, undefined);
});

test('opening the panel does not consume the main draft; only an explicit side command moves its question', async () => {
  const h = workbench(true);
  const state = h.open();
  const id = state.selectedTaskId;
  const index = h.index;
  index.conversationVisible = () => true;
  index.agentView = { ...index.agentView, taskId: id, connected: true, accountId: 'account', modelId: 'model', capabilities: ['session.side'] };
  let requested, resolve;
  h.agentManager.askSideChat = (task, requestId, prompt, history) => {
    requested = { id: task.id, prompt, history };
    return new Promise(r => { resolve = r; });
  };
  index.setDraft('Unsent main work', id);
  index.openSideChat();
  assert.equal(index.task().draft, 'Unsent main work');
  index.setDraft('/btw What changed?', id);
  await index.send();
  await settleCommands();
  assert.deepEqual(plain(requested), { id, prompt: 'What changed?', history: [] });
  assert.equal(h.calls.agentSends.length, 0);
  assert.equal(index.task().draft, '');
  index.setDraft('Continue main work', id);
  index.closeSideChat();
  resolve('Only a side reply.');
  await settleCommands();
  assert.equal(index.task().draft, 'Continue main work');
  index.openSideChat();
  assert.equal(index.sideChatView.turns[0].answer, 'Only a side reply.');
});

test('side replies, failure/retry drafts and cancellation are scoped to the originating chat and request', () => {
  const seen = [], stopped = [];
  const flow = new SideChatFlow(view => seen.push(plain(view)));
  flow.draft('a', 'Explain the error.');
  assert.equal(flow.start('a', 'one', () => stopped.push('one')), true);
  flow.draft('b', 'Other chat');
  assert.equal(flow.start('a', 'duplicate', () => {}), false);
  flow.stop('a');
  flow.finish('a', 'one', 'A late answer');
  assert.deepEqual(stopped, ['one']);
  assert.equal(flow.view('a').draft, 'Explain the error.');
  assert.equal(flow.view('b').draft, 'Other chat');
  assert.equal(flow.start('a', 'two', () => stopped.push('two')), true);
  flow.finish('a', 'two', null);
  assert.equal(flow.view('a').error, 'failed');
  assert.equal(flow.start('a', 'three', () => stopped.push('three')), true);
  flow.finish('a', 'three', 'Explanation');
  assert.deepEqual(plain(flow.view('a').turns), [{ question: 'Explain the error.', answer: 'Explanation' }]);
  flow.draft('a', 'Follow-up');
  assert.equal(flow.start('a', 'four', () => stopped.push('four')), true);
  flow.retain(['b']);
  flow.finish('a', 'four', 'Late after delete');
  assert.equal(flow.view('a').turns.length, 0);
  assert.deepEqual(stopped, ['one', 'four']);
  assert.ok(seen.length > 4);
});
