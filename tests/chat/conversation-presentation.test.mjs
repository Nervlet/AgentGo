import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const presentation = loadEts('entry/src/main/ets/features/chat/model/ConversationPresentation.ets');
const { conversationDisplayMessages: display, toolInputPreview } = presentation;
const { updateChatMessages } = loadEts('entry/src/main/ets/features/chat/model/MarkdownPresentation.ets',
  { './ConversationPresentation': presentation }, { Observed: target => target });
const plain = value => JSON.parse(JSON.stringify(value));
const msg = (id, role, text = '', extra = {}) => ({ id, role, text, content: [{ type: 'text', text }], status: 'completed', time: '10:00', ...extra });
const tool = (id, status = 'completed') => ({ type: 'toolCall', toolCallId: id, toolName: 'read', input: '{"path":"README.md"}', output: 'Contents', status });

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
  const rows = display([msg('u', 'user', 'Go'), msg('a', 'assistant', 'Reading'),
    msg('b', 'assistant', '', { content: [tool('read', 'running')] })], true);
  assert.deepEqual(Array.from(rows, row => row.kind), ['message', 'process']);
  assert.equal(rows[1].running, true); assert.equal(rows[1].items.length, 2);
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
