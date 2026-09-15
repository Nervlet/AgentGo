import assert from 'node:assert/strict';
import { test } from 'node:test';
import { parseMarkdown } from '../../chat-markdown/src/index.js';
import { conversationListModel, presentationModel, frameModel } from '../helpers/conversation-list-model.mjs';

const plain = value => JSON.parse(JSON.stringify(value));
function fixture() {
  let parses = 0;
  const { ConversationListData } = conversationListModel(source => { parses++; return parseMarkdown(source); });
  const data = new ConversationListData(), changes = [];
  data.registerDataChangeListener({ onDataReloaded: () => changes.push('reload'),
    onDatasetChange: operations => changes.push(...plain(operations)) });
  return { data, changes, parses: () => parses };
}
const message = (id, text, role = 'assistant') => new presentationModel.ChatMessageState({ id, role, text, time: '12:00' });
const rows = data => Array.from({ length: data.totalCount() }, (_, i) => data.getData(i));

test('1000-message history exposes lazy rows with stable message indexes and no width-dependent parsing', () => {
  const h = fixture();
  const messages = Array.from({ length: 1000 }, (_, i) => message('m' + i, 'Paragraph ' + i + '\n\nSecond paragraph', i % 2 ? 'assistant' : 'user'));
  h.data.update('task', messages);
  assert.equal(h.data.totalCount(), 2000); assert.equal(h.parses(), 500);
  const original = rows(h.data); h.changes.length = 0;
  for (let width = 280; width <= 800; width += 10) {
    // The list measures only its currently mounted rows when the available width changes.
    for (let i = 1300; i < 1310; i++) h.data.measure(h.data.getData(i).id, 40 + 800 / width);
  }
  assert.equal(h.parses(), 500); assert.deepEqual(h.changes, []);
  assert.equal(h.data.messageIndex('m999'), 1997);
  h.data.update('task', messages);
  rows(h.data).forEach((row, i) => assert.equal(row, original[i]));
  assert.equal(h.parses(), 500); assert.deepEqual(h.changes, []);
});

test('a multi-page reply is broken into independent paragraph, code and table rows without changing content', () => {
  const h = fixture();
  const source = 'Intro\n\n```js\nconst n = 1;\n```\n\n| A | B |\n| - | - |\n| 1 | 2 |\n\n' +
    Array.from({ length: 300 }, (_, i) => 'Paragraph ' + i).join('\n\n');
  h.data.update('task', [message('long', source)]);
  assert.equal(h.data.totalCount(), 304);
  assert.equal(h.data.getData(0).kind, 'header');
  assert.equal(h.data.getData(2).markdown.code, 'const n = 1;\n');
  assert.equal(h.data.getData(3).markdown.kind, 'table');
  assert.equal(h.data.getData(303).markdown.runs[0].text, 'Paragraph 299');
  assert.equal(new Set(rows(h.data).map(row => row.id)).size, h.data.totalCount());
});

test('streaming mutates only the changed Markdown block and appends rows without reloading history', () => {
  const h = fixture(), first = message('first', 'Unaffected'), last = message('last', 'Stable\n\nGrowing');
  h.data.update('task', [first, last]);
  const original = rows(h.data); h.changes.length = 0;
  last.update({ id: 'last', role: 'assistant', text: 'Stable\n\nGrowing text', time: '12:00' });
  h.data.update('task', [first, last]);
  assert.equal(h.parses(), 3); assert.deepEqual(h.changes, []);
  assert.equal(h.data.getData(4), original[4]);
  assert.equal(h.data.getData(4).markdown.runs[0].text, 'Growing text');
  assert.equal(h.data.getData(1).markdown, original[1].markdown);
  last.update({ id: 'last', role: 'assistant', text: 'Stable\n\nGrowing text\n\nNew block', time: '12:00' });
  h.data.update('task', [first, last]);
  assert.deepEqual(h.changes, [{ type: 'add', index: 5, count: 1 }]);
  assert.equal(h.data.getData(3), original[3]);
});

test('process disclosure inserts and removes only its rows, retaining following replies and expanded content state', () => {
  const h = fixture();
  const process = new presentationModel.ChatMessageState({ id: 'process', role: 'assistant', kind: 'process', text: '', time: '',
    items: [{ id: 'think', block: { type: 'thinking', text: 'First\n\nSecond' } },
      { id: 'tool', block: { type: 'toolCall', toolName: 'read', input: 'README', output: 'Result', status: 'completed' } }] });
  const reply = message('reply', 'Finished');
  h.data.update('task', [process, reply]); const replyRow = h.data.getData(1);
  process.expanded = true; h.changes.length = 0; h.data.update('task', [process, reply]);
  assert.deepEqual(h.changes, [{ type: 'add', index: 1, count: 2 }]);
  process.items[0].expanded = true; h.data.update('task', [process, reply]);
  assert.equal(rows(h.data).filter(row => row.kind === 'markdown').length, 3);
  process.items[1].expanded = true; h.data.update('task', [process, reply]);
  assert.deepEqual(rows(h.data).filter(row => row.kind === 'toolText').map(row => row.text), ['输入\nREADME', '输出预览\nResult']);
  const parsed = h.parses(); process.expanded = false; h.changes.length = 0; h.data.update('task', [process, reply]);
  assert.deepEqual(h.changes, [{ type: 'delete', index: 1, count: 6 }]);
  assert.equal(h.data.getData(1), replyRow);
  process.expanded = true; h.data.update('task', [process, reply]);
  assert.equal(h.parses(), parsed); assert.equal(process.items[0].expanded, true);
});

test('a replaced session releases its cached content, measurements and old navigation indexes', () => {
  const h = fixture(); h.data.update('first', [message('old', 'Old text')]);
  h.data.measure(h.data.getData(1).id, 10000);
  h.changes.length = 0; h.data.update('second', [message('new', 'New text')]);
  assert.equal(h.data.messageIndex('old'), -1); assert.equal(h.data.messageIndex('new'), 0);
  assert.ok(h.data.estimatedHeight() < 10000); assert.deepEqual(h.changes, ['reload']);
  h.data.measure('first:old:header', 20000); assert.ok(h.data.estimatedHeight() < 10000);
});

test('frame coalescing runs the newest update once and cancelled callbacks cannot modify a new gesture', () => {
  const frame = new frameModel.FrameUpdate(), callbacks = [], updates = [];
  const context = { postFrameCallback: callback => callbacks.push(callback) };
  for (let i = 0; i < 500; i++) frame.request(context, () => updates.push(i));
  assert.equal(callbacks.length, 1); callbacks.shift().onFrame(0); assert.deepEqual(updates, [499]);
  frame.request(context, () => updates.push('stale')); const stale = callbacks.shift(); frame.cancel();
  frame.request(context, () => updates.push('new')); stale.onFrame(0); callbacks.shift().onFrame(0);
  assert.deepEqual(updates, [499, 'new']);
});
