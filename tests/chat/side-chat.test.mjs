import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { loadEts, runEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { conversationListModel, presentationModel, frameModel } from '../helpers/conversation-list-model.mjs';
import { harness, task, plain } from '../helpers/conversation-pane-harness.mjs';
import { fixture, harness as workbench, model, settleCommands } from '../helpers/workbench-harness.mjs';

const sideChat = loadEts('entry/src/main/ets/features/chat/model/SideChat.ets');
const { SideChatFlow, sideChatCommand, sideChatTranscript, sideChatContextTurns, emptySideChat } = sideChat;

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
  pane.onEnqueue = () => assert.fail('side question must never reach queue');
  pane.onSend = () => { calls.side = (calls.side ?? 0) + 1; };
  assert.equal(pane.primaryCanSend(), true);
  pane.send();
  assert.equal(calls.side, 1);
  pane.composerComposing = true;
  pane.send();
  assert.equal(calls.side, 1);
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
  await index.openTool('side-chat');
  assert.equal(index.activeToolKind(), 'side-chat');
  assert.equal(index.toolsOpen, true);
  assert.equal(index.task().draft, 'Unsent main work');
  index.setDraft('/btw What changed?', id);
  await index.send();
  await settleCommands();
  assert.deepEqual(plain(requested), { id, prompt: 'What changed?', history: [] });
  assert.equal(h.calls.agentSends.length, 0);
  assert.equal(index.task().draft, '');
  index.setDraft('Continue main work', id);
  index.returnToChat();
  assert.equal(index.toolsOpen, false);
  resolve('Only a side reply.');
  await settleCommands();
  assert.equal(index.task().draft, 'Continue main work');
  await index.openTool('tree');
  assert.equal(index.activeToolKind(), 'tree');
  await index.openTool('side-chat');
  assert.equal(index.activeToolKind(), 'side-chat');
  assert.equal(index.workspace().tabs.filter(tool => tool.kind === 'side-chat').length, 1);
  assert.equal(index.sideChatView.turns[0].answer, 'Only a side reply.');
});

test('side chat is a shared tool destination for local and SSH chats', async () => {
  const remote = model.toolRailEntries(true, true).map(tab => tab.kind);
  for (const kind of ['tree', 'side-chat', 'browser', 'git']) assert.ok(remote.includes(kind));
  assert.deepEqual(plain(model.toolRailEntries(true, false).map(tab => tab.kind)), ['tree', 'side-chat', 'browser']);
  const state = fixture(), global = model.newGlobalTask();
  state.tasks.push(global); state.workspaces.push(model.newWorkspace('', '')); state.selectedTaskId = global.id;
  const h = workbench(true); h.open(state);
  const { index } = h;
  index.viewportWidth = 480;
  index.setDraft('/btw', global.id);
  await index.send();
  assert.equal(index.activeToolKind(), 'side-chat');
  assert.equal(index.chatVisible(), false, 'compact windows use the existing sequential tool page');
  assert.equal(index.toolFullscreen(), false);
  assert.equal(index.task().draft, '');
  index.viewportWidth = 1280;
  assert.equal(index.chatVisible(), true, 'wide windows use the existing split pane');
  assert.equal(index.activeToolKind(), 'side-chat');
  assert.equal(h.calls.localSends.length, 0);
  assert.equal(h.calls.connects.length, 0);
});

test('side chat uses the main transcript rows and keeps the live question when its reply arrives', () => {
  const flow = new SideChatFlow(() => {});
  const { ConversationListData } = conversationListModel();
  const list = new ConversationListData();
  flow.draft('session', 'This is my **literal question**');
  flow.start('session', 'request-1', () => {});
  const pending = presentationModel.updateChatMessages([], sideChatTranscript(flow.view('session')));
  list.update('session', pending);
  const question = list.getData(0);
  assert.equal(question.kind, 'message');
  assert.equal(question.message.text, 'This is my **literal question**');
  flow.finish('session', 'request-1', '## Reply\n\nOne **answer**');
  const completed = presentationModel.updateChatMessages(pending, sideChatTranscript(flow.view('session')));
  list.update('session', completed);
  assert.equal(list.getData(0), question, 'the question remains the same row, not a duplicate');
  assert.deepEqual(Array.from({ length: list.totalCount() }, (_, i) => list.getData(i).kind),
    ['message', 'header', 'markdown', 'markdown', 'replyActions']);
  assert.equal(presentationModel.assistantReplyText(completed[1]), '## Reply\n\nOne **answer**');
  assert.deepEqual(plain(sideChatContextTurns(flow.view('session'))),
    [{ question: 'This is my **literal question**', answer: '## Reply\n\nOne **answer**' }]);
  assert.equal(sideChatTranscript(flow.view('another session')).length, 0);
});

test('the side composer only submits its own visible draft after IME composition', () => {
  const source = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/SideChatPane.ets', import.meta.url), 'utf8');
  const exports = {};
  const models = {
    '../model/SideChat': sideChat, '../model/MarkdownPresentation': presentationModel,
    '../model/ConversationListData': conversationListModel(), '../../../shared/model/FrameUpdate': frameModel
  };
  runEts(compileArkUIController(source, 'SideChatPane'), { exports, Scroller: class {}, require: name => models[name] });
  const pane = new exports.SideChatPane();
  let count = 0;
  pane.onSend = () => count++;
  pane.view = { ...emptySideChat('one'), draft: 'Explain this' };
  pane.available = true;
  pane.submit('one');
  pane.visible = true;
  pane.submit('two');
  pane.composing = true;
  pane.submit('one');
  assert.equal(count, 0);
  pane.composing = false;
  pane.submit('one');
  pane.view.requestId = 'pending';
  pane.submit('one');
  pane.view.requestId = '';
  pane.available = false;
  pane.submit('one');
  assert.equal(count, 1);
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
  assert.deepEqual(plain(sideChatContextTurns(flow.view('a'))), [{ question: 'Explain the error.', answer: 'Explanation' }]);
  flow.draft('a', 'Follow-up');
  assert.equal(flow.start('a', 'four', () => stopped.push('four')), true);
  flow.retain(['b']);
  flow.finish('a', 'four', 'Late after delete');
  assert.equal(flow.view('a').turns.length, 0);
  assert.deepEqual(stopped, ['one', 'four']);
  assert.ok(seen.length > 4);
});
