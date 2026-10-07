import assert from 'node:assert/strict';
import { test } from 'node:test';
import { parseMarkdown } from '../../packages/chat-markdown/src/index.js';
import { conversationPresentation as presentation, presentationModel } from '../helpers/conversation-list-model.mjs';

const { conversationDisplayMessages: display, toolInputPreview } = presentation;
const { updateChatMessages, updateMarkdownBlocks } = presentationModel;
const plain = value => JSON.parse(JSON.stringify(value));
const msg = (id, role, text = '', extra = {}) => ({ id, role, text, content: [{ type: 'text', text }], status: 'completed', time: '10:00', ...extra });
const tool = (id, status = 'completed') => ({ type: 'toolCall', toolCallId: id, toolName: 'read', input: '{"path":"README.md"}', output: 'Contents', status });

test('every step shows the clock time of its own start, falling back to the owning message', () => {
  const startedAt = '2026-10-06T06:32:15.000Z', date = new Date(startedAt);
  const clock = date.getHours().toString().padStart(2, '0') + ':' + date.getMinutes().toString().padStart(2, '0');
  const source = [msg('a1', 'assistant', '', { time: '14:35', content: [
    { type: 'thinking', text: 'Checking files', startedAt },
    tool('read')] })];
  const state = updateChatMessages([], display(source))[0];
  assert.equal(state.kind, 'process');
  assert.equal(state.items[0].time, clock);
  assert.equal(state.items[1].time, '14:35', 'tool steps replayed from native history fall back to the message time');
  // A live stamp refreshes only that row and keeps the rest of the process panel.
  const live = structuredClone(source);
  live[0].content[1].startedAt = startedAt;
  const next = updateChatMessages([state], display(live))[0];
  assert.equal(next.items[0], state.items[0]);
  assert.equal(state.items[1].time, clock);
});

test('latest errors stay in their turn, earlier errors collapse and manual disclosure survives updates', () => {
  const source = [msg('u1', 'user', 'One'), msg('error1', 'assistant', '', { content: [], error: 'HTTP 503', status: 'failed' })];
  const before = JSON.stringify(source), first = updateChatMessages([], display(source));
  assert.equal(first[1].errorCollapsed, false);
  const later = [...source, msg('u2', 'user', 'Two'), msg('error2', 'assistant', '', { content: [], error: 'HTTP 503', status: 'failed' })];
  const next = updateChatMessages(first, display(later));
  assert.equal(next[1].errorCollapsed, true); assert.equal(next[3].errorCollapsed, false);
  next[1].errorExpanded = true;
  const updated = updateChatMessages(next, display(later, true));
  assert.equal(updated[1], next[1]); assert.equal(updated[1].errorExpanded, true);
  assert.equal(updated[3].errorCollapsed, true); assert.equal(JSON.stringify(source), before);
  const stopped = display([msg('u', 'user', 'Stop'), msg('stopped', 'assistant', '', { content: [], status: 'interrupted' })]);
  assert.equal(stopped[1].status, 'interrupted'); assert.equal(stopped[1].error, undefined);
});

test('uploaded photos display with the user question without transport footers or duplicate image process rows', () => {
  const refs = [{name:'截图一.jpg',path:'/home/me/.nervlet-attachments/upload.a/one.jpg'},
    {name:'截图二.jpg',path:'/home/me/.nervlet-attachments/upload.b/two.jpg'}];
  const hint = '[Image: original 2584x1828, displayed at 2000x1415. Multiply coordinates by 1.29 to map to original image.]';
  const text = '比较这两张图\n\nUploaded files (absolute paths on the current machine):\n' + refs.map(JSON.stringify).join('\n') + '\n\n' + hint + '\n' + hint;
  const source = msg('photos', 'user', text, {content:[{type:'text',text},
    {type:'image',mimeType:'image/jpeg',detailRef:'entry:1'}, {type:'image',mimeType:'image/png',detailRef:'entry:2'}]});
  const before = JSON.stringify(source), shown = display([source]);
  assert.equal(shown.length, 1); assert.equal(shown[0].text, '比较这两张图');
  assert.deepEqual(plain(shown[0].attachments.map(file => [file.name,file.detailRef])), [['截图一.jpg','entry:1'],['截图二.jpg','entry:2']]);
  assert.equal(JSON.stringify(source), before);
  const state = updateChatMessages([],shown)[0];
  assert.equal(state.attachments.length,2); assert.equal(state.blocks.filter(block=>block.type==='image').length,2);
});

test('mixed uploaded files, live images and literal prose retain their identities', () => {
  const refs=[{name:'notes.md',path:'/work/notes.md'},{name:'photo.dat',path:'/work/photo.dat'}];
  const body='正文里保留 /work/example.jpg 和 [图片]';
  const text=body+'\n\nUploaded files (absolute paths on the current machine):\n'+refs.map(JSON.stringify).join('\n');
  const shown=display([msg('mixed','user',text,{images:[{path:'/work/photo.dat',mimeType:'image/png'}]})])[0];
  assert.equal(shown.text,body); assert.equal(shown.attachments.length,2);
  assert.equal(shown.attachments[0].name,'photo.dat'); assert.equal(shown.attachments[1].name,'notes.md');
  for(const literal of [text+'\n补充说明',text+'\n'+JSON.stringify({name:'manual',path:'/x',extra:true}),
    '这是我写的 [Image: original 2584x1828, displayed at 2000x1415. Multiply coordinates by 1.29 to map to original image.]',
    '末尾空白保留  \n']) {
    assert.equal(display([msg('literal','user',literal)])[0].text,literal);
  }
});

test('empty streaming assistant envelopes cannot reserve gaps between the introduction and final answer', () => {
  const source = [msg('u', 'user', 'Inspect project'), msg('intro', 'assistant', 'I will inspect it'),
    ...Array.from({ length: 26 }, (_, n) => msg('empty-' + n, 'assistant')),
    msg('final', 'assistant', 'Project summary')];
  const before = JSON.stringify(source), rows = display(source);
  assert.deepEqual(Array.from(rows, row => row.id), ['u', 'process-u', 'final']);
  assert.equal(rows[1].items.length, 1);
  assert.equal(rows[1].items[0].block.text, 'I will inspect it');
  assert.equal(JSON.stringify(source), before, 'presentation must not rewrite saved history');
  assert.equal(display([msg('empty', 'assistant'), msg('spaces', 'assistant', ' \n')]).length, 0);
  assert.equal(display([msg('invalid', 'assistant', 'Obsolete plain text', { content: [] })]).length, 0);
});

test('a turn keeps ordered thinking and tools in process while rendering only its trailing final answer', () => {
  const rows = display([msg('u', 'user', 'Fix'), msg('a', 'assistant', 'Plan\nDone', { content: [
    { type: 'thinking', text: 'Check assumptions' }, { type: 'text', text: 'Plan' }, tool('read'),
    { type: 'thinking', text: ' ' }, { type: 'text', text: 'Done' }
  ] })]);
  assert.equal(rows.length, 3);
  assert.deepEqual(Array.from(rows[1].items, item => item.block.type), ['thinking', 'text', 'toolCall']);
  assert.equal(rows[2].text, 'Done');
  assert.equal(rows[1].items[2].block.output, 'Contents');
});

test('tool-only ending never promotes an earlier progress message to a final answer', () => {
  for (const runId of [undefined, 'new-run']) {
    const rows = display([msg('u', 'user', 'Go', { runId }), msg('a', 'assistant', 'Reading', { runId }),
      msg('b', 'assistant', '', { runId, content: [tool('read', 'running')] })], true, runId);
    assert.deepEqual(Array.from(rows, row => row.kind), ['message', 'process']);
    assert.equal(rows[1].running, true); assert.equal(rows[1].items.length, 2);
  }
});

test('each user turn has its own process and only the active tail shows running state', () => {
  const rows = display([msg('u1', 'user', 'One'), msg('t1', 'assistant', '', { content: [tool('one')] }),
    msg('a1', 'assistant', 'First answer'), msg('u2', 'user', 'Two'),
    msg('a2', 'assistant', '', { content: [{ type: 'thinking', text: 'Reasoning' }] })], true);
  assert.deepEqual(Array.from(rows, row => row.id), ['u1', 'process-u1', 'a1', 'u2', 'process-u2']);
  assert.equal(rows[1].running, false); assert.equal(rows[4].running, true);
});

test('failed and interrupted process states remain inspectable without blank final cards', () => {
  for (const status of ['failed', 'interrupted']) {
    const rows = display([msg('u', 'user', 'Go'), msg('t', 'assistant', '', { content: [tool('read', status)] }),
      msg('failed', 'assistant', '', { content: [], error: 'Model failed', status: 'failed' })]);
    const states = updateChatMessages([], rows);
    assert.match(states[1].summary, status === 'failed' ? /失败/ : /中断/);
    assert.equal(states[2].error, 'Model failed'); assert.equal(states[2].blocks.length, 0);
  }
});

test('streamed block updates retain row and tool disclosure identities and settle the running summary', () => {
  const source = [msg('u', 'user', 'Go'), msg('a', 'assistant', '', { content: [tool('read', 'running')] })];
  const original = updateChatMessages([], display(source, true));
  original[1].expanded = true; original[1].items[0].expanded = true;
  const next = plain(source); next[1].content[0].output = 'Longer output';
  next[1].content[0].status = 'completed'; next.push(msg('final', 'assistant', 'Done'));
  const updated = updateChatMessages(original, display(next, false));
  assert.equal(updated[0], original[0]); assert.equal(updated[1], original[1]);
  assert.equal(updated[1].expanded, true); assert.equal(updated[1].items[0], original[1].items[0]);
  assert.equal(updated[1].items[0].expanded, true); assert.equal(updated[1].items[0].output, 'Longer output');
  assert.equal(updated[1].running, false);
});

test('image answers survive final separation and malformed images do not manufacture rows', () => {
  const rows = display([msg('u', 'user', 'Draw'), msg('a', 'assistant', '', { content: [
    { type: 'thinking', text: '' }, { type: 'image', mimeType: 'image/png', data: 'aGVsbG8=' }
  ] })]);
  assert.equal(rows.length, 2); assert.equal(rows[1].content[0].type, 'image');
  assert.equal(display([msg('a', 'assistant', '', { content: [{ type: 'image', mimeType: 'text/html', data: 'x' }] })]).length, 0);
});

test('tool preview tolerates malformed and extension-specific inputs while showing useful targets', () => {
  assert.equal(toolInputPreview('{"command":"git  status\\n--short"}'), 'git status --short');
  assert.equal(toolInputPreview('null'), 'null');
  assert.equal(toolInputPreview('{broken'), '{broken');
  assert.equal(toolInputPreview('x'.repeat(1000)).length, 180);
});

test('a replayed tool keeps its expanded identity when its fallback is adopted into an assistant message', () => {
  const source = [msg('u', 'user', 'Go'), msg('tool-read', 'assistant', '', { runId: 'run', content: [tool('read')] })];
  const rows = updateChatMessages([], display(source)); rows[1].items[0].expanded = true;
  const adopted = [source[0], msg('real-assistant', 'assistant', '', { runId: 'run', content: [tool('read')] })];
  const next = updateChatMessages(rows, display(adopted));
  assert.equal(next[1].items[0], rows[1].items[0]); assert.equal(next[1].items[0].expanded, true);
});

test('file summaries include confirmed changes only and distinguish equal names without parsing patches', () => {
  const change = (id, path, status = 'completed', extra = {}) => ({ id, time: '', block: {
    type: 'toolCall', toolName: 'edit', status,
    diff: { path, patch: '', added: 1, removed: 1, truncated: false, ...extra }
  } });
  const items = [change('a', 'src/index.ts'), change('b', 'src/index.ts'),
    change('c', 'tests/index.ts'), change('failed', 'secret.ts', 'failed'),
    change('active', 'active.ts', 'running'), change('cancelled', 'cancelled.ts', 'interrupted'),
    change('same', 'unchanged.ts', 'completed', { added: 0, removed: 0 }),
    change('trimmed', 'image.bin', 'completed', { added: 0, removed: 0, truncated: true })];
  const before = JSON.stringify(items);
  assert.deepEqual(plain(presentation.processFileChanges(items)), [
    { path: 'src/index.ts', label: 'src/index.ts', blockIds: ['a', 'b'] },
    { path: 'tests/index.ts', label: 'tests/index.ts', blockIds: ['c'] },
    { path: 'image.bin', label: 'image.bin', blockIds: ['trimmed'] }
  ]);
  assert.equal(JSON.stringify(items), before);
  assert.match(presentation.processSummary(items, false), /修改了 3 个文件.*有失败/);
  assert.match(presentation.processSummary(items, true), /^正在处理/);
  const message = { ...msg('process', 'assistant'), kind: 'process', items };
  const states = updateChatMessages([], [message]);
  const cached = states[0].changedFiles;
  assert.equal(updateChatMessages(states, [message])[0].changedFiles, cached);
  const next = plain(message); next.items[4].block.status = 'completed';
  assert.equal(updateChatMessages(states, [next])[0].changedFiles.length, 4);
});

test('streaming an unfinished fence preserves code identity and existing block state through closure', () => {
  const prefix = '说明\n\n```python\n';
  let blocks = updateMarkdownBlocks([], parseMarkdown(prefix + 'print('));
  const paragraph = blocks[0], code = blocks[1], runs = paragraph.runs;
  for (const ending of ['print("你', 'print("你好")\n', 'print("你好")\n```', 'print("你好")\n```\n\n结束']) {
    blocks = updateMarkdownBlocks(blocks, parseMarkdown(prefix + ending));
    assert.equal(blocks[0], paragraph); assert.equal(blocks[0].runs, runs); assert.equal(blocks[1], code);
    assert.equal(code.highlight.map(t => t.text).join(''), code.code);
  }
  assert.equal(blocks.length, 3);
});

test('streamed text and equal-length replacements update observed messages without recreating their identity', () => {
  const first = { id: 'a', role: 'assistant', text: 'abc', time: '10:00' };
  let items = updateChatMessages([], [first]); const retained = items[0];
  items = updateChatMessages(items, [{ ...first, text: 'xyz' }, { ...first, id: 'b', text: 'next' }]);
  assert.equal(items[0], retained); assert.equal(items[0].text, 'xyz');
  items = updateChatMessages(items, [{ ...first, text: 'xyz123' }]); assert.equal(items.length, 1);
  assert.equal(items[0], retained); assert.equal(items[0].text, 'xyz123');
});

test('streamed emphasis and paragraph tails replace incomplete runs without replacing stable blocks', () => {
  const source = '**修复**\n\n- \x60/model\x60 和 \x60/thinking\x60 选择器中的自定义保存键位失效\n' +
    '- **扩展 UI prompt 事件**：保留同一个段落的后续文字\n' +
    '- **RPC \x60clear_queue\x60**：清空排队消息\n\n## 完整标题 — 2026-09-14';
  let states = [], retained;
  for (let length = 3; length <= source.length + 2; length += 3) {
    const prefix = source.slice(0, length);
    const prior = new Map(states.map(block => [block.id, block]));
    states = updateMarkdownBlocks(states, parseMarkdown(prefix));
    if (!retained) retained = states[0];
    assert.equal(states[0], retained);
    for (const block of states) if (prior.has(block.id)) assert.equal(block, prior.get(block.id));
  }
  assert.deepEqual(states[0].runs.map(run => [run.text, run.bold]), [['修复', true]]);
  assert.deepEqual(states.map(block => block.runs.map(run => run.text).join('')), [
    '修复', '/model 和 /thinking 选择器中的自定义保存键位失效',
    '扩展 UI prompt 事件：保留同一个段落的后续文字', 'RPC clear_queue：清空排队消息',
    '完整标题 — 2026-09-14'
  ]);
});
