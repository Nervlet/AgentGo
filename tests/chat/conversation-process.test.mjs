import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { conversationListModel, conversationPresentation, presentationModel } from '../helpers/conversation-list-model.mjs';

const { conversationDisplayMessages: display } = conversationPresentation;
const { updateChatMessages, assistantReplyText } = presentationModel;
const { ConversationListData } = conversationListModel();
const rows = data => Array.from({ length: data.totalCount() }, (_, i) => data.getData(i));
const tool = (id, status = 'running') => ({ type: 'toolCall', toolName: 'bash', toolCallId: id,
  input: '{"command":"echo sample"}', output: 'private tool output', status });
const message = (id, content, status = 'completed') => ({ id, role: 'assistant', text: '', content, status, time: '10:00', runId: 'run' });
const question = { id: 'user', role: 'user', text: 'Inspect', time: '10:00', runId: 'run' };
function show(source, running = true, previous = []) {
  const states = updateChatMessages(previous, display(source, running, 'run'));
  states.filter(value => value.kind === 'process').forEach(value => { value.expanded = true; });
  return states;
}

test('live narration stays fully visible in chronological main-list rows while tool and thinking bodies stay collapsed', () => {
  const fence = String.fromCharCode(96).repeat(3);
  const first = 'Check configuration.\n\n- item one\n- item two\n\n' + fence + 'sh\necho sample\n' + fence;
  const second = '10 streams still fail at 23 seconds.\n\nCollect profiling data next.';
  const source = [question, message('steps', [
    { type: 'text', text: first }, { type: 'thinking', text: 'private reasoning' }, tool('one'),
    { type: 'text', text: second }, tool('two')])];
  const before = JSON.stringify(source), data = new ConversationListData(), states = show(source);
  data.update('task', states);
  const visible = rows(data);
  assert.equal(states.length, 2);
  assert.equal(states[1].running, true);
  assert.ok(visible.length > 5, 'no three-row inner viewport');
  assert.deepEqual([...new Set(visible.filter(row => row.kind === 'markdown').map(row => row.content.text))], [first, second]);
  assert.deepEqual(visible.filter(row => row.kind === 'content').map(row => row.content.type), ['thinking', 'toolCall', 'toolCall']);
  assert.ok(!visible.some(row => row.kind === 'toolText' || row.kind === 'toolDiff'));
  assert.ok(!visible.some(row => row.kind === 'replyActions'), 'progress is not yet a final answer');
  assert.ok(visible.filter(row => row.kind === 'markdown').every(row => row.message.kind === 'process'));
  assert.equal(JSON.stringify(source), before);
  assert.equal(assistantReplyText(states[1]), '');
});

test('one thousand collapsed tool headers remain virtualized and retain row identities as live input appends', () => {
  const source = [question, message('calls', Array.from({ length: 1000 }, (_, i) => tool('tool-' + i)))];
  const data = new ConversationListData(); let states = show(source);
  data.update('task', states);
  const retained = rows(data).find(row => row.content?.id === 'run:tool:tool-700'), changes = [];
  data.registerDataChangeListener({ onDatasetChange: ops => changes.push(...JSON.parse(JSON.stringify(ops))) });
  assert.equal(data.totalCount(), 1003);
  source[1].content[999].status = 'completed';
  states = show(source, true, states); data.update('task', states);
  assert.equal(rows(data).find(row => row.id === retained.id), retained);
  assert.deepEqual(changes, []);
  source[1].content.push(tool('tool-1000'));
  states = show(source, true, states); data.update('task', states);
  assert.deepEqual(changes, [{ type: 'add', index: 1003, count: 1 }]);
  assert.equal(data.totalCount(), 1004);
});

test('streaming final text stays in the live process until completion and retains its Markdown identity when separated', () => {
  const source = [question, message('steps', [tool('read', 'completed')]),
    message('final', [{ type: 'thinking', text: 'Verify' }, { type: 'text', text: 'Final result' }], 'streaming')];
  const data = new ConversationListData(); let states = show(source);
  data.update('task', states);
  const progress = states.find(value => value.kind === 'process');
  const retained = rows(data).find(row => row.content?.id === 'final:1'), markdown = retained.markdown;
  assert.ok(retained); assert.equal(retained.messageId, progress.id);
  assert.equal(states.some(value => value.id === 'final'), false);
  source[2].status = 'completed';
  // Finishing an assistant envelope is not finishing the entire run.
  states = show(source, true, states); data.update('task', states);
  assert.equal(rows(data).find(row => row.id === retained.id), retained);
  assert.equal(states.some(value => value.id === 'final'), false);
  states = updateChatMessages(states, display(source, false, 'run'));
  states.find(value => value.kind === 'process').expanded = false;
  data.update('task', states);
  const final = rows(data).find(row => row.id === retained.id);
  assert.equal(final, retained); assert.equal(final.markdown, markdown); assert.equal(final.messageId, 'final');
  assert.equal(final.message.kind, 'message'); assert.equal(final.inset, false);
  assert.equal(assistantReplyText(final.message), 'Final result');
  assert.equal(rows(data).filter(row => row.kind === 'replyActions').length, 1);
  assert.equal(rows(data).filter(row => row.kind === 'content').length, 0);
});

test('ordinary text remains visible when a native checkpoint adds a full-text detail reference', () => {
  const source = [question, message('steps', [
    { type: 'text', text: 'Readable progress preview', detailRef: 'entry:0' }, tool('one')])];
  const data = new ConversationListData(), states = show(source);
  data.update('task', states);
  const preview = rows(data).find(row => row.kind === 'markdown');
  assert.equal(preview.content.text, 'Readable progress preview');
  const footer = rows(data).find(row => row.kind === 'textDetail');
  assert.ok(footer); assert.equal(rows(data).some(row => row.kind === 'detail'), false);
  footer.content.expanded = true; data.update('task', states);
  assert.equal(rows(data).find(row => row.id === preview.id), preview);
  assert.equal(rows(data).filter(row => row.kind === 'detail').length, 1);
  const sourceText = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/ConversationContentBlock.ets', import.meta.url), 'utf8');
  assert.match(sourceText, /this.previewVisible \? \(this.block.expanded \? this.localized\(\$r\('app.string.chat_collapse_full_content'\)\) : this.localized\(\$r\('app.string.chat_view_full_content'\)\)\)/);
});

test('plain streaming chat does not manufacture an execution-process card and text IDs stay stable when tools arrive', () => {
  const source = [question, message('plain', [{ type: 'text', text: 'Inspect first' }], 'streaming')];
  const data = new ConversationListData(); let states = show(source);
  data.update('task', states);
  assert.equal(states.some(value => value.kind === 'process'), false);
  const retained = rows(data).find(row => row.kind === 'markdown');
  source[1].content.push(tool('read'));
  states = show(source, true, states); data.update('task', states);
  const moved = rows(data).find(row => row.id === retained.id);
  assert.equal(moved, retained); assert.equal(moved.messageId, 'process-user');
  assert.equal(moved.content.text, 'Inspect first');
});

test('the process header no longer owns a nested scroll or compact text renderer', () => {
  const source = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/ConversationProcess.ets', import.meta.url), 'utf8');
  assert.doesNotMatch(source, /List\(|LazyForEach|Scroller|compactPreview|processViewportHeight|setTimeout/);
  // The header keeps a 44 vp touch target and grows with large text.
  assert.match(source, /constraintSize\(\{ minHeight: ComponentMetrics.touchSize \}\)/);
  assert.match(source, /this.message.running && !this.message.expanded/);
});
