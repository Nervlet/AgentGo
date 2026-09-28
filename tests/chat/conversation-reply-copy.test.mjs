import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
import { conversationListModel, presentationModel } from '../helpers/conversation-list-model.mjs';

const { ChatMessageState, assistantReplyText } = presentationModel;
const { conversationDisplayMessages } = loadEts('entry/src/main/ets/features/chat/model/ConversationPresentation.ets');
const source = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/ConversationReplyActions.ets', import.meta.url), 'utf8');
const code = compileArkUIController(source, 'ConversationReplyActions');
const message = (text, extra = {}) => new ChatMessageState({ id: 'reply', role: 'assistant', text, time: '12:00', ...extra });
const rows = data => Array.from({ length: data.totalCount() }, (_, i) => data.getData(i));
function fixture(value = message('Answer'), write = async () => {}) {
  const writes = [], notices = [], timers = new Map(); let nextTimer = 0;
  const dependencies = {
    '../model/MarkdownPresentation': presentationModel,
    '@kit.BasicServicesKit': { pasteboard: {
      MIMETYPE_TEXT_PLAIN: 'text/plain', createData: (type, text) => ({ type, text }),
      getSystemPasteboard: () => ({ setData: async data => { writes.push(data); await write(data); } })
    } }
  };
  const out = {};
  runInNewContext(code, { exports: out, require(name) { assert.ok(name in dependencies, name); return dependencies[name]; },
    setTimeout(fn) { const id = ++nextTimer; timers.set(id, fn); return id; }, clearTimeout(id) { timers.delete(id); } });
  const component = new out.ConversationReplyActions(); component.message = value;
  component.getUIContext = () => ({ getPromptAction: () => ({ showToast: ({ message }) => notices.push(message) }) });
  component.aboutToAppear();
  return { component, writes, notices, timers, change(value) { component.message = value; component.messageChanged(); } };
}
const deferred = () => { let resolve, reject; const promise = new Promise((a, b) => { resolve = a; reject = b; }); return { promise, resolve, reject }; };

test('copy text preserves original Markdown and whitespace, excluding thoughts, tools, images and error notices', () => {
  const first = '  # 标题\n\n- **中文🙂**\n\n```ts\nconst n = 1;\n```\n';
  const second = '\n| A | B |\n| - | - |\n| 1 | 2 |\n\n[链接](https://example.com)  \n';
  const value = message('DO NOT COPY THE FALLBACK', { error: 'Do not copy error', content: [
    { type: 'thinking', text: 'Private thought' }, { type: 'text', text: first },
    { type: 'toolCall', toolName: 'bash', input: 'secret input', output: 'tool log', text: 'tool metadata' },
    { type: 'image', data: 'AAAA', mimeType: 'image/png' },
    { type: 'text', text: 'Failed process notice', status: 'failed' }, { type: 'text', text: second }
  ] });
  assert.equal(assistantReplyText(value), first + '\n' + second);
});

test('only final answers get a footer; expanded process commentary never enters the copied answer', () => {
  const raw = [
    { id: 'u', role: 'user', text: 'Question', time: '' },
    { id: 'work', role: 'assistant', text: '', time: '', content: [
      { type: 'thinking', text: 'Thinking' }, { type: 'text', text: 'Let me check' },
      { type: 'toolCall', toolCallId: 't', toolName: 'read', output: 'Tool result' }
    ] },
    { id: 'final', role: 'assistant', text: '# Answer\n\nDone', time: '' }
  ];
  const messages = conversationDisplayMessages(raw).map(value => new ChatMessageState(value));
  const process = messages.find(value => value.kind === 'process'); process.expanded = true;
  process.items.forEach(item => { item.expanded = true; });
  const data = new (conversationListModel().ConversationListData)(); data.update('task', messages);
  const actions = rows(data).filter(row => row.kind === 'replyActions');
  assert.equal(actions.length, 1); assert.equal(actions[0], rows(data).at(-1));
  assert.equal(assistantReplyText(actions[0].message), '# Answer\n\nDone');
  assert.equal(assistantReplyText(process), ''); assert.equal(assistantReplyText(messages[0]), '');
});

test('empty, image-only, tool-only and error-only replies have no copy footer', async () => {
  for (const value of [message(''), message(' \n '), message('', { content: [], error: 'Failure' }),
    message('', { content: [{ type: 'image', mimeType: 'image/png', data: 'AAAA' }] }),
    message('', { content: [{ type: 'toolCall', toolName: 'read', toolCallId: 'tool' }] }),
    message('notice', { content: [{ type: 'text', text: 'notice', status: 'failed' }] }),
    message('process text', { kind: 'process' }), message('Question', { role: 'user' })]) {
    const data = new (conversationListModel().ConversationListData)(); data.update('task', [value]);
    assert.equal(rows(data).some(row => row.kind === 'replyActions'), false);
    const h = fixture(value); await h.component.copyReply(); assert.equal(h.writes.length, 0); h.component.aboutToDisappear();
  }
});

test('an interrupted answer copies the available body without appending the error', async () => {
  const h = fixture(message('Partial answer', { status: 'interrupted', error: 'Connection lost' }));
  await h.component.copyReply(); assert.equal(h.writes[0].text, 'Partial answer'); h.component.aboutToDisappear();
});

test('copy writes the full offscreen answer to the system clipboard and briefly confirms success', async () => {
  const text = Array.from({ length: 5000 }, (_, i) => `第 ${i} 行 **Markdown**`).join('\n\n');
  const h = fixture(message(text)); await h.component.copyReply();
  assert.deepEqual(h.writes, [{ type: 'text/plain', text }]); assert.equal(h.component.copied, true);
  assert.equal(h.component.copying, false); assert.equal(h.timers.size, 1);
  [...h.timers.values()][0](); assert.equal(h.component.copied, false); h.component.aboutToDisappear();
});

test('repeated taps are serialized while the system clipboard is busy', async () => {
  const gate = deferred(), h = fixture(message('Answer'), () => gate.promise);
  const first = h.component.copyReply(); await h.component.copyReply();
  assert.equal(h.writes.length, 1); assert.equal(h.component.copying, true);
  gate.resolve(); await first; assert.equal(h.component.copied, true); assert.equal(h.component.copying, false);
  await h.component.copyReply(); assert.equal(h.writes.length, 2); assert.equal(h.timers.size, 1); h.component.aboutToDisappear();
});

test('clipboard failure gives a retryable non-sensitive error instead of a success check', async () => {
  let failed = true;
  const h = fixture(message('Answer'), async () => { if (failed) throw Error('native/private details'); });
  await h.component.copyReply(); assert.deepEqual(h.notices, ['复制失败，请重试']);
  assert.equal(h.component.copied, false); assert.equal(h.component.copying, false); assert.equal(h.timers.size, 0);
  failed = false; await h.component.copyReply(); assert.equal(h.component.copied, true); h.component.aboutToDisappear();
});

test('streaming resets the success check and the next copy uses the latest Markdown', async () => {
  const value = message('First'), h = fixture(value); await h.component.copyReply();
  value.update({ id: 'reply', role: 'assistant', text: 'First\n\nSecond', time: '' }); h.component.messageChanged();
  assert.equal(h.component.copied, false); assert.equal(h.timers.size, 0);
  await h.component.copyReply(); assert.equal(h.writes[1].text, 'First\n\nSecond'); h.component.aboutToDisappear();
});

test('a pending copy snapshots click-time text, but cannot confirm newer streamed content', async () => {
  const gate = deferred(), value = message('First'), h = fixture(value, () => gate.promise);
  const copying = h.component.copyReply();
  value.update({ id: 'reply', role: 'assistant', text: 'First and second', time: '' }); h.component.messageChanged();
  gate.resolve(); await copying;
  assert.equal(h.writes[0].text, 'First'); assert.equal(h.component.copied, false); assert.equal(h.component.copying, false);
  await h.component.copyReply(); assert.equal(h.writes[1].text, 'First and second'); h.component.aboutToDisappear();
});

test('late clipboard completion or failure cannot affect a different message', async () => {
  for (const fail of [false, true]) {
    const gate = deferred(), h = fixture(message('Old'), () => gate.promise); const copying = h.component.copyReply();
    h.change(message('New', { id: 'other' }));
    if (fail) gate.reject(Error('late error')); else gate.resolve();
    await copying; assert.equal(h.component.copied, false); assert.equal(h.component.copying, false);
    assert.deepEqual(h.notices, []); assert.equal(h.timers.size, 0); h.component.aboutToDisappear();
  }
});

test('unmount cancels feedback and fences late clipboard results even after remounting the same reply', async () => {
  const first = deferred(), second = deferred(); let count = 0;
  const h = fixture(message('Answer'), () => (++count === 1 ? first.promise : second.promise));
  const oldCopy = h.component.copyReply(); h.component.aboutToDisappear(); h.component.aboutToAppear();
  const newCopy = h.component.copyReply(); first.resolve(); await oldCopy;
  assert.equal(h.component.copying, true); assert.equal(h.component.copied, false);
  second.resolve(); await newCopy; assert.equal(h.component.copied, true);
  h.component.aboutToDisappear(); assert.equal(h.timers.size, 0); assert.equal(h.component.copied, false);
});

test('an unmounted copy failure does not toast or change state', async () => {
  const gate = deferred(), h = fixture(message('Answer'), () => gate.promise); const copying = h.component.copyReply();
  h.component.aboutToDisappear(); gate.reject(Error('late error')); await copying;
  assert.deepEqual(h.notices, []); assert.equal(h.component.copied, false); assert.equal(h.timers.size, 0);
});

test('lazy and fallback renderers reuse the same accessible, neutral copy action', () => {
  const list = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/ConversationListItem.ets', import.meta.url), 'utf8');
  const fallback = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/ConversationMessage.ets', import.meta.url), 'utf8');
  assert.match(list, /this\.row\.kind === 'replyActions'[\s\S]*?ConversationReplyActions\(\{ message: this\.row\.message \}\)/);
  assert.match(fallback, /ConversationReplyActions\(\{ message: this\.message \}\)/);
  assert.match(source, /minHeight: ComponentMetrics\.touchSize, minWidth: ComponentMetrics\.touchSize/);
  assert.match(source, /accessibilityText\(/); assert.match(source, /复制完整回答/);
  assert.match(source, /\.enabled\(!this\.copying\)/); assert.doesNotMatch(source, /\.opacity\(|#[a-fA-F0-9]{6}/);
  assert.match(source, /maxWidth: '100%'/); assert.match(source, /ActionLabel\(/);
});
