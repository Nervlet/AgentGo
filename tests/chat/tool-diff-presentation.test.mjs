import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { loadEts } from '../helpers/ets-loader.mjs';
import { conversationListModel, presentationModel } from '../helpers/conversation-list-model.mjs';
const { presentToolDiff, toolDiffNotice, diffTextColumns, toolDiffCount } = loadEts('entry/src/main/ets/features/chat/model/ToolDiffPresentation.ets', {}, { Observed: value => value });
const plain = value => JSON.parse(JSON.stringify(value));
const diff = (patch, extra = {}) => ({ path: 'src/App.ts', patch, added: 1, removed: 1, truncated: false, ...extra });
const allLines = result => result.chunks.flatMap(chunk => chunk.lines);
const rows = data => Array.from({ length: data.totalCount() }, (_, i) => data.getData(i));

test('unified hunks retain real old and new line numbers, context and no-newline markers', () => {
  const result = presentToolDiff(diff('--- a/src/App.ts\n+++ b/src/App.ts\n@@ -10,3 +20,4 @@ main\n context\n-before\n+after\n+++ literal\n tail\n\\ No newline at end of file\n@@ -60 +71 @@\n-old\n+new\n'));
  assert.equal(result.parsed, true);
  assert.deepEqual(plain(allLines(result).map(line => [line.kind, line.oldLine, line.newLine, line.text])), [
    ['context', '10', '20', 'context'], ['remove', '11', '', 'before'], ['add', '', '21', 'after'],
    ['add', '', '22', '++ literal'], ['context', '12', '23', 'tail'], ['meta', '', '', '\\ No newline at end of file'],
    ['remove', '60', '', 'old'], ['add', '', '71', 'new']
  ]);
  assert.equal(result.chunks.length, 2);
});

test('a long hunk stays in bounded lazy slices without losing changed lines', () => {
  const source = '@@ -0,0 +1,137 @@\n' + Array.from({ length: 137 }, (_, i) => '+line ' + (i + 1)).join('\n');
  const result = presentToolDiff(diff(source));
  assert.equal(result.chunks.length, 12);
  assert.ok(result.chunks.every(chunk => chunk.lines.length <= 12));
  assert.equal(allLines(result).length, 137);
  assert.equal(allLines(result).at(-1).newLine, '137');
  assert.equal(result.truncated, false);
  assert.equal(new Set(result.chunks.map(chunk => chunk.id)).size, result.chunks.length);
});

test('malformed, CRLF, blank and huge records are bounded without manufacturing a successful edit', () => {
  const raw = presentToolDiff(diff('+not a unified hunk\n-raw text'));
  assert.equal(raw.parsed, false); assert.ok(allLines(raw).every(line => line.kind === 'meta'));
  const crlf = presentToolDiff(diff('@@ -1 +1 @@\r\n-old\r\n+new\r\n'));
  assert.equal(allLines(crlf)[1].text, 'new');
  assert.equal(presentToolDiff(diff('')).chunks.length, 0);
  const huge = presentToolDiff(diff('@@ -0,0 +1,2000 @@\n' + '+x\n'.repeat(2000)));
  assert.equal(allLines(huge).length, 1200); assert.equal(huge.truncated, true);
  const line = presentToolDiff(diff('@@ -0,0 +1 @@\n+' + 'x'.repeat(10000)));
  assert.ok(allLines(line)[0].text.length < 4200); assert.equal(line.truncated, true);
  assert.match(toolDiffNotice(undefined, 'failed'), /失败.*没有可确认/);
  assert.match(toolDiffNotice(undefined, 'interrupted'), /中断/);
  assert.match(toolDiffNotice(undefined, 'completed'), /未记录/);
  assert.equal(toolDiffNotice(undefined, 'running'), '');
  assert.match(toolDiffNotice(diff('', { added: 0, removed: 0 }), 'completed'), /未产生/);
  assert.match(toolDiffNotice(diff('patch'), 'completed', true), /截断/);
  assert.equal(diffTextColumns('abc\t中😀'), 8);
  assert.equal(toolDiffCount(9999), '9999'); assert.equal(toolDiffCount(12000), '1.2万');
  assert.equal(toolDiffCount(100000000), '1亿');
  assert.equal(presentToolDiff(diff('@@ -' + '9'.repeat(400) + ' +1 @@\n-old')).parsed, false);
});

function fixture(patch) {
  const data = new (conversationListModel().ConversationListData)();
  const block = { type: 'toolCall', toolCallId: 'edit-one', toolName: 'edit', status: 'completed',
    input: JSON.stringify({ path: 'src/App.ts', oldText: 'old', newText: 'new' }), output: 'Updated src/App.ts', diff: diff(patch) };
  const process = new presentationModel.ChatMessageState({ id: 'process', role: 'assistant', kind: 'process', text: '', time: '',
    items: [{ id: 'edit-one', block }] });
  const reply = new presentationModel.ChatMessageState({ id: 'reply', role: 'assistant', text: 'Done', time: '' });
  process.expanded = true;
  return { data, block, process, reply };
}

test('diff expansion inserts lazy rows and retains source history, following answer and cached hunks', () => {
  const h = fixture('@@ -0,0 +1,25 @@\n' + '+line\n'.repeat(25));
  const changes = [];
  h.data.registerDataChangeListener({ onDatasetChange: ops => changes.push(...plain(ops)), onDataReloaded() { throw Error('legacy notification'); } });
  h.data.update('first', [h.process, h.reply]);
  const reply = rows(h.data).find(row => row.messageId === 'reply');
  assert.equal(rows(h.data).filter(row => row.kind === 'toolDiff').length, 0);
  h.process.items[0].expanded = true; changes.length = 0; h.data.update('first', [h.process, h.reply]);
  const chunks = rows(h.data).filter(row => row.kind === 'toolDiff');
  assert.equal(chunks.length, 3); assert.ok(chunks.every(row => row.diff.lines.length <= 12));
  assert.equal(rows(h.data).filter(row => row.kind === 'toolText').length, 0, 'do not re-render full replacement input or duplicate patch output');
  assert.equal(rows(h.data).find(row => row.messageId === 'reply'), reply);
  assert.deepEqual(changes, [{ type: 'add', index: 2, count: 4 }]);
  h.process.items[0].expanded = false; h.data.update('first', [h.process, h.reply]);
  h.process.items[0].expanded = true; h.data.update('first', [h.process, h.reply]);
  assert.equal(rows(h.data).find(row => row.kind === 'toolDiff').diff, chunks[0].diff);
  h.data.update('other', []); h.data.update('first', [h.process, h.reply]);
  assert.equal(rows(h.data).filter(row => row.kind === 'toolDiff').length, 3);
  assert.ok(changes.some(change => change.type === 'reload'));
  assert.equal(h.block.input.includes('oldText'), true, 'saved tool input stays intact');
});

test('diff completion updates existing tool identity and separate calls never share historical patches', () => {
  const h = fixture('@@ -1 +1 @@\n-old\n+first\n');
  h.process.items[0].expanded = true; h.data.update('task', [h.process]);
  const first = rows(h.data).find(row => row.kind === 'toolDiff');
  const secondBlock = { ...h.block, toolCallId: 'edit-two', diff: diff('@@ -1 +1 @@\n-first\n+second\n') };
  h.process.update({ id: 'process', role: 'assistant', kind: 'process', text: '', time: '',
    items: [{ id: 'edit-one', block: h.block }, { id: 'edit-two', block: secondBlock }] });
  h.process.items[1].expanded = true; h.data.update('task', [h.process]);
  const chunks = rows(h.data).filter(row => row.kind === 'toolDiff');
  assert.equal(chunks[0], first);
  assert.equal(chunks[0].diff.lines[1].text, 'first'); assert.equal(chunks[1].diff.lines[1].text, 'second');
  assert.notEqual(chunks[0].diff.id, chunks[1].diff.id);
});


test('unavailable large or binary file preview is labeled consistently at the expanded list entrance', () => {
  const h = fixture(''); h.block.diff.truncated = true; h.process.items[0].expanded = true;
  h.data.update('task', [h.process]);
  const notes = rows(h.data).filter(row => row.kind === 'toolNote').map(row => row.text);
  assert.equal(rows(h.data).some(row => row.kind === 'toolDiff'), false);
  assert.match(notes[0], /^差异预览不可用/); assert.ok(notes.some(note => /无法生成文本预览/.test(note)));
  assert.equal(notes.some(note => /未产生文本差异|部分差异/.test(note)), false);
});

test('native diff line identity changes when hunk numbers change with identical code', () => {
  const source = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/ToolDiffView.ets', import.meta.url), 'utf8');
  const expression = source.match(/\}, \(line: ToolDiffLine\) => ([^\n]+)\)/)?.[1];
  assert.ok(expression);
  const key = new Function('line', 'return ' + expression);
  const old = { id: 'line-1', kind: 'context', oldLine: '1', newLine: '1', text: 'unchanged code' };
  assert.notEqual(key(old), key({ ...old, oldLine: '200', newLine: '220' }));
  assert.equal(key(old), key({ ...old }));
});

test('compact diff counts follow language changes without rewriting the source count', () => {
  const state = { language: 'en' };
  const model = loadEts('entry/src/main/ets/features/chat/model/ToolDiffPresentation.ets', {},
    { Observed: value => value, __testLocaleState: state });
  assert.equal(model.toolDiffCount(12000), '12K');
  assert.equal(model.toolDiffCount(100000000), '100M');
  state.language = 'zh-CN';
  assert.equal(model.toolDiffCount(12000), '1.2万');
  assert.equal(model.toolDiffCount(100000000), '1亿');
});
