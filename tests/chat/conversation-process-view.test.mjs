import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { navigation, sources, plain, ScrollSource, task, harness, visible, readHistory, diffTask, expandDiff, narrationTask, finishNarration, mainRows } from '../helpers/conversation-pane-harness.mjs';

test('opening process details stays at the reading position and disclosure survives streaming and width changes', () => {
  const h = harness(); const next = task('process', 0);
  next.messages = [{ id: 'u', role: 'user', text: 'Inspect', time: '' },
    { id: 'p', role: 'assistant', text: '', time: '', content: [{ type: 'toolCall', toolCallId: 't', toolName: 'read', status: 'running' }] }];
  next.status = 'running'; h.open(next); h.flush(); h.calls.scroll.length = 0;
  const process = h.pane.displayedMessages[1];
  assert.equal(process.expanded, false); h.pane.toggleProcess(process); h.flush();
  assert.equal(process.expanded, true); assert.equal(h.pane.followLatest, false); assert.deepEqual(h.calls.scroll, []);
  h.pane.task.messages[1].content[0].output = 'updated output'; h.pane.onTaskChanged();
  h.pane.historyWidth = 350; h.pane.onTaskChanged(); h.flush();
  assert.equal(h.pane.displayedMessages[1], process); assert.equal(process.expanded, true);
  assert.deepEqual(h.calls.scroll, []);
  h.open(task('other')); h.flush(); h.open(next); h.flush();
  assert.equal(h.pane.displayedMessages[1].expanded, true);
});

test('text commentary remains inspectable in the structured process view', () => {
  const h = harness(); const next = task('commentary', 0);
  next.messages = [{ id: 'u', role: 'user', text: 'Inspect', time: '' },
    { id: 'intro', role: 'assistant', text: 'Reading files', content: [{ type: 'text', text: 'Reading files' }], time: '' },
    { id: 'final', role: 'assistant', text: 'Finished', content: [{ type: 'text', text: 'Finished' }], time: '' }];
  h.open(next); h.flush(); assert.equal(h.pane.displayedMessages[1].kind, 'process');
  assert.equal(h.pane.hasStructuredProcess(), false);
  h.pane.followLatest = false; h.pane.executionHistory = ['Read README']; h.pane.onAuxiliaryContentChanged(); h.flush();
  assert.equal(h.pane.hasUnseenOutput, true);
});

test('fold reflow preserves message and reply-footer anchors and scrolling to the top replaces them', () => {
  for (const id of ['first:first-user-1:message', 'first:first-assistant-0:reply-actions']) {
    const h = harness(); h.ready(); const index = h.pane.listData.indexOf(id);
    const top = h.scroller.top(index); h.scroller.offset = top + 23;
    h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped();
    assert.equal(h.pane.readingAnchorId, id);
    h.scroller.positions.set(index, top + 80); h.pane.viewportSizeChanged({ width: 390, height: 600 });
    h.flush(); assert.ok(Math.abs(h.scroller.offset - (top + 103)) < 0.001); assert.equal(h.pane.followLatest, false);
    h.scroller.offset = 0; h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped();
    assert.equal(h.pane.readingAnchorId, 'first:first-user-0:message'); h.calls.scroll.length = 0;
    h.scroller.positions.set(index, top + 300); h.pane.scheduleMeasurements(); h.flush();
    assert.equal(h.scroller.offset, 0); assert.deepEqual(h.calls.scroll, []);
  }
});

test('tool diff disclosure and its reading slice survive fold resizing and returning from another session', () => {
  const h = harness(), source = diffTask(); expandDiff(h, source);
  const index = Array.from({ length: h.pane.listData.totalCount() }, (_, i) => i).find(i => h.pane.listData.getData(i).kind === 'toolDiff');
  h.scroller.offset = h.scroller.top(index) + 12; h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped();
  const anchor = h.pane.readingAnchorId, offset = h.pane.readingAnchorOffset;
  for (const width of [280, 940, 320]) { h.pane.historyWidth = width; h.pane.viewportSizeChanged({ width, height: 600 }); h.pane.onTaskChanged(); h.flush(); }
  assert.equal(h.pane.displayedMessages[1].items[0].expanded, true);
  h.open(task('other', 1)); h.flush(); h.open(source); h.flush();
  assert.equal(h.pane.displayedMessages[1].expanded, true); assert.equal(h.pane.displayedMessages[1].items[0].expanded, true);
  assert.equal(h.pane.readingAnchorId, anchor); assert.equal(h.pane.readingAnchorOffset, offset);
  assert.equal(h.pane.listData.getData(h.pane.listData.indexOf(anchor)).kind, 'toolDiff');
  assert.equal(h.scroller.offset, h.scroller.top(index) + 12);
});

test('tool disclosure survives cancelled fork preview and explicit collapse stays collapsed after switching', () => {
  const h = harness(), source = diffTask(); expandDiff(h, source);
  h.open({ ...source, forkDraft: { messageId: 'diff-user', sourceLabel: 'Original', originalDraft: '' } }); h.flush();
  assert.equal(h.pane.displayedMessages.length, 1);
  h.open(source); h.flush(); assert.equal(h.pane.displayedMessages[1].items[0].expanded, true);
  h.pane.beforeDisclosure(); h.pane.displayedMessages[1].items[0].expanded = false; h.pane.contentDisclosureChanged();
  h.open(task('other', 1)); h.flush(); h.open(source); h.flush();
  assert.equal(h.pane.displayedMessages[1].items[0].expanded, false);
});

test('disclosure history is bounded and an evicted diff anchor falls back to its visible tool header', () => {
  const h = harness(), first = diffTask('first-diff'); expandDiff(h, first);
  const index = Array.from({ length: h.pane.listData.totalCount() }, (_, i) => i).find(i => h.pane.listData.getData(i).kind === 'toolDiff');
  h.scroller.offset = h.scroller.top(index) + 12; h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped();
  for (let i = 0; i < 34; i++) expandDiff(h, diffTask('later-' + i));
  assert.ok(h.pane.expandedContentByTask.size <= 32); assert.equal(h.pane.expandedContentByTask.has(first.id), false);
  h.open(first); h.flush();
  assert.equal(h.pane.displayedMessages[1].items[0].expanded, false);
  const anchor = h.pane.listData.getData(h.pane.listData.indexOf(h.pane.readingAnchorId));
  assert.equal(anchor.kind, 'content'); assert.equal(anchor.content.toolName, 'edit'); assert.equal(h.pane.readingAnchorOffset, 0);
});

test('one session disclosure cache has a fixed bound, prioritizes its reading block and releases removed history', () => {
  const h = harness(), source = diffTask('many-diffs', 520); expandDiff(h, source);
  const block = h.pane.displayedMessages[1].items[0]; h.pane.readingAnchorId = source.id + ':' + block.id + ':diff:' + block.id + ':chunk-0';
  h.pane.rememberContentDisclosure();
  const retained = h.pane.expandedContentByTask.get(source.id);
  assert.equal(retained.size, 512); assert.equal(retained.has(block.id), true);
  h.open({ ...source, messages: source.messages.slice(0, 1) }); h.flush();
  assert.equal(h.pane.expandedContentByTask.has(source.id), false);
});

test('queue sheet callbacks captured for an old task cannot cancel or restore into the newly selected session', () => {
  const h = harness(); h.open(task('first', 1));
  const source = sources.get('ConversationPane');
  const cancelBody = source.match(/onCancel: \(requestId: string\) => \{([^}]+)\}/)?.[1];
  const restoreBody = source.match(/onRestore: \(entry: AgentQueuedMessage\) => \{([^}]+)\}/)?.[1];
  assert.ok(cancelBody); assert.ok(restoreBody);
  const cancel = new Function('taskId', 'requestId', cancelBody).bind(h.pane, 'first');
  const restore = new Function('taskId', 'entry', restoreBody).bind(h.pane, 'first');
  const calls = []; h.pane.onCancelQueued = id => calls.push(['cancel', id]); h.pane.restoreQueuedEntry = entry => calls.push(['restore', entry.requestId]);
  cancel('queue-1'); restore({ requestId: 'queue-1' });
  assert.deepEqual(calls, [['cancel', 'queue-1'], ['restore', 'queue-1']]);
  h.open(task('second', 1)); calls.length = 0;
  cancel('queue-1'); restore({ requestId: 'queue-1', prompt: 'Old image', images: [{ path: '/work/image.png', mimeType: 'image/png' }] });
  assert.deepEqual(calls, []);
});

test('live process starts folded, survives folding after manual expansion, and collapses all details on completion', () => {
  const h = harness(), source = { ...diffTask('live-tools', 20), status: 'running' };
  h.open(source); h.flush();
  let process = h.pane.displayedMessages.find(m => m.kind === 'process');
  assert.equal(process.expanded, false);
  assert.ok(!mainRows(h).some(row => row.kind === 'content' && row.content?.type === 'toolCall'), 'tool headers stay folded');
  h.pane.toggleProcess(process); h.flush();
  assert.equal(process.expanded, true);
  assert.ok(mainRows(h).some(row => row.kind === 'content' && row.content?.type === 'toolCall'));
  process.items[0].expanded = true; h.pane.contentDisclosureChanged();
  for (const width of [280, 940, 320]) { h.pane.historyWidth = width; h.pane.viewportSizeChanged({width,height:600}); h.pane.onTaskChanged(); h.flush(); }
  assert.equal(process.expanded, true); assert.equal(process.items[0].expanded, true);
  h.pane.toggleProcess(process);
  source.messages[1].content.push({type:'toolCall',toolName:'read',toolCallId:'later',status:'running'});
  h.open(source); h.flush(); assert.equal(process.expanded, false, 'new output respects a manual collapse');
  h.pane.toggleProcess(process); h.pane.jumpToLatest(); h.flush();
  const done = { ...source, status: 'idle', messages: source.messages.concat({id:'final',role:'assistant',text:'All done',content:[{type:'text',text:'All done'}],time:'10:02'}) };
  h.open(done); h.flush(); process = h.pane.displayedMessages.find(m => m.kind === 'process');
  assert.equal(process.expanded, false); assert.ok(process.items.every(b => !b.expanded));
  assert.ok(h.pane.displayedMessages.some(m => m.text === 'All done'));
  h.pane.toggleProcess(process); h.open(done); h.flush();
  assert.equal(process.expanded, true, 'a completed process can be manually reopened');
});

test('live process starts folded while manual expansion keeps stage and tool disclosure through folding and task switches', () => {
  const h = harness(), source = narrationTask();
  h.open(source); h.flush();
  let process = h.pane.displayedMessages[1];
  assert.equal(process.expanded, false);
  assert.equal(process.items.at(-1).text, '10 streams still fail at 23 seconds.');
  assert.ok(!mainRows(h).some(row => row.kind === 'markdown' && row.content.text === process.items.at(-1).text));
  h.pane.toggleProcess(process); h.flush();
  assert.equal(process.expanded, true);
  const tool = process.items.find(block => block.type === 'toolCall');
  tool.expanded = true; h.pane.contentDisclosureChanged();
  const textRow = mainRows(h).find(row => row.kind === 'markdown' && row.content.id === process.items.at(-1).id);
  assert.ok(textRow);
  for (const width of [280, 940, 320]) {
    h.pane.historyWidth = width; h.pane.viewportSizeChanged({ width, height: 600 }); h.pane.onTaskChanged(); h.flush();
    assert.equal(mainRows(h).find(row => row.id === textRow.id), textRow);
    assert.equal(process.expanded, true); assert.equal(tool.expanded, true);
  }
  h.open(task('another', 1)); h.flush(); h.open(source); h.flush();
  process = h.pane.displayedMessages[1];
  assert.equal(process.expanded, true);
  assert.equal(process.items.find(block => block.type === 'toolCall').expanded, true);
  assert.ok(mainRows(h).some(row => row.kind === 'markdown' && row.content.text === '10 streams still fail at 23 seconds.'));
});

test('completion folds only after the whole run ends, never after an individual assistant message or tool', () => {
  const h = harness(), source = narrationTask('envelope');
  h.open(source); h.flush(); const process = h.pane.displayedMessages[1];
  source.messages.at(-1).status = 'completed';
  h.open(source); h.flush(); assert.equal(process.running, true); assert.equal(process.expanded, false);
  assert.ok(!mainRows(h).some(row => row.kind === 'markdown' && row.content.text === source.messages.at(-1).text));
  h.pane.jumpToLatest(); h.flush(); h.open(finishNarration(source)); h.flush();
  assert.equal(process.running, false); assert.equal(process.expanded, false);
  assert.deepEqual(mainRows(h).filter(row => row.kind === 'markdown').map(row => row.content.text), ['Final result']);
});

test('reading progress defers automatic completion collapse until returning to latest without changing the reading anchor', () => {
  const h = harness(), source = narrationTask('reading-progress');
  h.open(source); h.flush();
  const process = h.pane.displayedMessages[1];
  h.pane.toggleProcess(process); h.flush();
  const row = mainRows(h).find(row => row.kind === 'markdown');
  const index = h.pane.listData.indexOf(row.id);
  readHistory(h, index * (400 / 3) + 21); h.calls.scroll.length = 0;
  const anchor = h.pane.readingAnchorId;
  assert.equal(anchor, row.id); assert.equal(h.pane.followLatest, false);
  h.open(finishNarration(source)); h.flush();
  assert.equal(process.expanded, true); assert.equal(h.pane.readingAnchorId, anchor);
  assert.ok(h.pane.listData.indexOf(anchor) >= 0);
  assert.ok(!h.calls.scroll.some(call => call.kind === 'edge'));
  h.pane.jumpToLatest(); h.flush();
  assert.equal(process.expanded, false); assert.ok(process.items.every(block => !block.expanded));
  assert.ok(mainRows(h).some(row => row.content?.text === 'Final result'));
});

test('selecting live text keeps the copy menu and process intact when the final answer arrives', () => {
  const h = harness(), source = narrationTask('select-progress');
  h.open(source); h.flush(); const process = h.pane.displayedMessages[1];
  h.pane.toggleProcess(process); h.flush();
  const dismissed = h.calls.dismiss;
  h.calls.selecting = true; h.calls.scroll.length = 0;
  h.open(finishNarration(source)); h.flush();
  assert.equal(process.expanded, true); assert.equal(h.calls.selecting, true); assert.equal(h.calls.dismiss, dismissed);
  assert.equal(h.pane.followLatest, false); assert.ok(!h.calls.scroll.some(call => call.kind === 'edge'));
  h.pane.jumpToLatest(); h.flush();
  assert.equal(process.expanded, false); assert.equal(h.calls.selecting, false);
});

test('a manual completed-process disclosure cancels any deferred automatic collapse', () => {
  const h = harness(), source = narrationTask('manual-progress');
  h.open(source); h.flush();
  const process = h.pane.displayedMessages[1];
  h.pane.toggleProcess(process); h.flush();
  const row = mainRows(h).find(row => row.kind === 'markdown');
  readHistory(h, h.pane.listData.indexOf(row.id) * (400 / 3) + 21);
  const done = finishNarration(source); h.open(done); h.flush(); assert.equal(process.expanded, true);
  h.pane.toggleProcess(process); h.pane.toggleProcess(process);
  h.pane.jumpToLatest(); h.flush(); h.open(done); h.flush();
  assert.equal(process.expanded, true);
});

test('a stopped run between committed messages uses the recovery signal rather than mistaking completed tool steps for success', () => {
  const h = harness(), source = { ...diffTask('between-steps', 3), status: 'running' };
  source.messages[1].content.unshift({ type: 'text', text: 'Work is still in progress.' });
  h.open(source); h.flush(); const process = h.pane.displayedMessages[1];
  const before = JSON.stringify(source.messages);
  h.pane.interrupted = true; h.open({ ...source, status: 'idle' }); h.flush();
  assert.equal(process.status, 'interrupted'); assert.equal(process.expanded, false); assert.match(process.summary, /已中断/);
  assert.ok(!mainRows(h).some(row => row.kind === 'markdown' && row.content.text === 'Work is still in progress.'));
  h.pane.toggleProcess(process); h.flush();
  assert.ok(mainRows(h).some(row => row.kind === 'markdown' && row.content.text === 'Work is still in progress.'));
  assert.equal(h.pane.displayedMessages.at(-1).status, 'interrupted');
  assert.equal(h.pane.recoveryMessageId(), source.messages[1].id);
  assert.equal(JSON.stringify(source.messages), before, 'the display override must not rewrite native completed messages');
});

test('a late interruption keeps the process folded and manual disclosure still works', () => {
  for (const manual of [false, true]) {
    const h = harness(), source = { ...diffTask('late-stop-' + manual, 3), status: 'running' };
    h.open(source); h.flush(); const process = h.pane.displayedMessages[1];
    h.open({ ...source, status: 'idle' }); h.flush(); assert.equal(process.expanded, false);
    if (manual) { h.pane.toggleProcess(process); h.pane.toggleProcess(process); }
    h.pane.interrupted = true; h.pane.onRecoveryChanged(); h.flush();
    assert.equal(process.status, 'interrupted'); assert.equal(process.expanded, false);
    assert.match(process.summary, /已中断/);
    h.pane.toggleProcess(process); h.flush(); assert.equal(process.expanded, true);
  }
});

test('failed and interrupted turns retain progress, errors and recovery instead of collapsing like success', () => {
  for (const status of ['failed', 'interrupted']) {
    const h = harness(), source = narrationTask(status);
    h.open(source); h.flush(); const process = h.pane.displayedMessages[1];
    if (status === 'interrupted') h.pane.interrupted = true;
    const stopped = finishNarration(source, status); h.open(stopped); h.flush();
    assert.equal(process.status, status); assert.equal(process.expanded, false);
    assert.ok(!mainRows(h).some(row => row.kind === 'markdown' && row.content.text === '10 streams still fail at 23 seconds.'));
    h.pane.toggleProcess(process); h.flush();
    assert.ok(mainRows(h).some(row => row.kind === 'markdown' && row.content.text === '10 streams still fail at 23 seconds.'));
    if (status === 'failed') assert.ok(mainRows(h).some(row => row.kind === 'error' && row.text === 'Network failure'));
    else assert.equal(h.pane.recoveryMessageId(), stopped.messages.at(-1).id);
    h.pane.toggleProcess(process); h.open(stopped); h.flush(); assert.equal(process.expanded, false);
    // A fresh authoritative snapshot also exposes the last failed turn after manual expansion.
    const restored = harness(); restored.open(stopped); restored.flush();
    assert.equal(restored.pane.displayedMessages[1].expanded, false);
    restored.pane.toggleProcess(restored.pane.displayedMessages[1]); restored.flush();
    assert.ok(restored.pane.listData.totalCount() > 1);
  }
});

test('a process finished in another session collapses on return while fork previews do not end the live phase', () => {
  const h=harness(), source={...diffTask('away-tools',4),status:'running'};
  h.open(source);h.flush();let process=h.pane.displayedMessages[1];
  h.open({...source,forkDraft:{messageId:'away-tools-user',sourceLabel:'Original',originalDraft:''}});h.flush();
  h.open(source);h.flush();assert.equal(h.pane.displayedMessages[1].expanded,false);
  h.pane.toggleProcess(h.pane.displayedMessages[1]);
  h.open(task('other',1));h.flush();h.open({...source,status:'failed'});h.flush();
  assert.equal(h.pane.displayedMessages[1].expanded,false);
});

test('a successful final answer hides earlier failed attempts in the same turn', () => {
  const h = harness(), source = task('recovered-turn', 0);
  source.status = 'completed';
  source.messages = [
    { id: 'recovered-user', role: 'user', text: 'Deploy', time: '' },
    { id: 'recovered-1', role: 'assistant', runId: 'attempt-1', status: 'failed', error: 'Codex connection interrupted', text: '', time: '' },
    { id: 'recovered-2', role: 'assistant', runId: 'attempt-2', status: 'failed', error: 'Codex connection interrupted', text: '', time: '' },
    { id: 'recovered-3', role: 'assistant', runId: 'attempt-3', status: 'failed', error: 'Codex connection interrupted', text: '', time: '' },
    { id: 'recovered-final', role: 'assistant', runId: 'attempt-4', status: 'completed', text: 'Deployment verified', content: [{ type: 'text', text: 'Deployment verified' }], time: '' }
  ];
  h.open(source); h.flush();
  const assistants = h.pane.displayedMessages.filter(message => message.role === 'assistant');
  assert.equal(assistants.length, 1);
  assert.equal(assistants[0].text, 'Deployment verified');
  assert.equal(assistants.filter(message => message.error).length, 0);
});

test('a continued turn hides earlier failed attempts and keeps the newest run', () => {
  const h = harness(), source = task('continued-runs', 0);
  source.status = 'idle';
  source.messages = [
    { id: 'continued-user', role: 'user', text: 'Deploy', time: '' },
    { id: 'continued-1', role: 'assistant', runId: 'run-1', status: 'failed', error: 'Network failure', text: 'first attempt',
      content: [{ type: 'text', text: 'first attempt' }] },
    { id: 'continued-2', role: 'assistant', runId: 'run-2', status: 'failed', error: 'Network failure', text: 'second attempt',
      content: [{ type: 'text', text: 'second attempt' }] },
    { id: 'continued-3', role: 'assistant', runId: 'run-3', status: 'failed', error: 'Network failure', text: 'latest attempt',
      content: [{ type: 'text', text: 'latest attempt' }] }
  ];
  h.open(source); h.flush();
  const text = h.pane.displayedMessages.map(message => message.text).join('\n');
  assert.ok(!text.includes('first attempt'));
  assert.ok(!text.includes('second attempt'));
  assert.ok(text.includes('latest attempt'));
  assert.equal(h.pane.displayedMessages.filter(message => message.role === 'user').length, 1);
});

test('all changed files expand independently and clicks route the saved turn without scrolling into tool logs', async () => {
  const h = harness(), source = diffTask('summary', 4), opened = [];
  source.messages[1].turnChanges = { turnId: 'native-user', root: '/project', state: 'completed', fileCount: 5, files: Array.from({ length: 5 }, (_, i) =>
    ({ path: 'src/file-' + i + '.ts', previousPath: '', status: 'M', added: i + 1, removed: 1, binary: false })) };
  const savedChanges = source.messages[1].turnChanges; source.messages[1].turnChanges = { ...savedChanges, files: [] };
  h.pane.onReadChanges = async () => savedChanges;
  h.pane.onOpenTurnDiff = (...args) => opened.push(args);
  h.open(source); h.flush();
  const process = h.pane.displayedMessages[1];
  assert.equal(process.expanded, false); assert.equal(process.filesExpanded, false);
  h.pane.toggleFiles(process); await new Promise(resolve => setImmediate(resolve)); h.flush();
  assert.equal(process.filesExpanded, true); assert.equal(process.expanded, false);
  const rows = () => Array.from({ length: h.pane.listData.totalCount() }, (_, i) => h.pane.listData.getData(i));
  assert.equal(rows().filter(r => r.kind === 'changedFile').length, 5);
  const scrolls = h.calls.scroll.length;
  h.pane.openProcessFile(process, 'src/file-4.ts'); h.flush();
  assert.deepEqual(opened, [['summary', 'native-user', 'src/file-4.ts']]);
  assert.equal(h.calls.scroll.length, scrolls);
  assert.equal(rows().filter(r => r.kind === 'toolDiff').length, 0);
  for (const width of [280, 940, 320]) {
    h.pane.historyWidth = width; h.pane.viewportSizeChanged({ width, height: 600 }); h.pane.onTaskChanged(); h.flush();
    assert.equal(process.filesExpanded, true); assert.equal(process.expanded, false);
  }
  h.open(task('other', 1)); h.flush();
  h.pane.openProcessFile(process, 'src/file-0.ts'); assert.equal(opened.length, 1);
  h.open(source); h.flush();
  assert.equal(h.pane.displayedMessages[1].filesExpanded, true);
  h.pane.toggleFiles(h.pane.displayedMessages[1]); h.flush();
  assert.equal(rows().filter(r => r.kind === 'changedFile').length, 0);
});

test('transport errors are independent of whichever history page is displayed', () => {
  const h = harness(), source = task('error', 1);
  source.messages[1].error = '模型服务暂不可用';
  h.open(source); h.flush();
  h.pane.agentError = '';
  assert.equal(h.pane.connectionError(), '');
  h.pane.agentError = 'SSH 已断开';
  assert.equal(h.pane.connectionError(), 'SSH 已断开');
  h.open(task('healthy', 1)); h.flush();
  assert.equal(h.pane.connectionError(), 'SSH 已断开');
  h.pane.agentError = '';
  assert.equal(h.pane.connectionError(), '');
});

test('expanded historical errors survive folding and switching conversations', () => {
  const h = harness(), source = task('error-disclosure', 2);
  source.messages[1].error = 'HTTP 503'; source.messages[1].status = 'failed';
  h.open(source); h.flush();
  const error = h.pane.displayedMessages.find(message => message.error);
  assert.equal(error.errorCollapsed, true);
  h.pane.beforeDisclosure(); error.errorExpanded = true; h.pane.contentDisclosureChanged(); h.flush();
  for (const width of [280, 940, 320]) {
    h.pane.historyWidth = width; h.pane.viewportSizeChanged({ width, height: 600 }); h.pane.onTaskChanged(); h.flush();
    assert.equal(h.pane.displayedMessages.find(message => message.error).errorExpanded, true);
  }
  h.open(task('other-error', 1)); h.flush(); h.open(source); h.flush();
  assert.equal(h.pane.displayedMessages.find(message => message.error).errorExpanded, true);
});

test('latest-input editing and continuation follow the current tail and execution state', () => {
 const h = harness(), pane = h.pane;
 pane.task = task('edit', 2); pane.history = { revision: '4', total: 4 }; pane.agentConnected = true; pane.capabilities = ['session.edit'];
 const first = { ...pane.task.messages[0], piEntryId: '1' }, last = { ...pane.task.messages[2], piEntryId: '3' };
 assert.equal(pane.canEdit(first), false); assert.equal(pane.canEdit(last), true);
 pane.task.status = 'running'; pane.agentRunning = true; assert.equal(pane.canEdit(last), false); pane.task.status = 'idle'; pane.agentRunning = false;
 pane.interrupted = true; assert.equal(pane.showContinue(), true);
 pane.task.forkDraft = { editing: true, messageId: last.id, entryId: '3' };
 assert.equal(pane.showContinue(), false); assert.match(pane.placeholder(), /重新发送/); pane.task.forkDraft = undefined;
 pane.history.after = '4'; assert.equal(pane.canEdit(last), false);
});

test('language changes relabel cached process rows without replacing scroll anchors, disclosures, drafts, or active state', () => {
  const locale = { language: 'zh-CN' }, h = harness(locale);
  const source = narrationTask('localized-live');
  source.draft = '用户草稿 stays exactly as written';
  source.attachments = [{ id: 'attachment-one', name: '设计.png', status: 'ready' }];
  const process = expandDiff(h, source);
  const tool = process.items.find(block => block.type === 'toolCall');
  process.filesExpanded = true;
  const originalMessages = source.messages, originalAttachments = source.attachments;
  const originalRows = mainRows(h), originalBlocks = process.items.slice();
  const rowIndex = originalRows.findIndex(row => row.kind === 'toolDiff');
  assert.ok(rowIndex >= 0);
  h.scroller.offset = h.scroller.top(rowIndex) + 12;
  h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped(); h.flush();
  const readingId = h.pane.readingAnchorId, readingOffset = h.pane.readingAnchorOffset;
  const paneOffset = h.scroller.offset, oldSummary = process.summary;
  h.pane.modelPickerOpen = true; h.pane.queueModeOpen = true; h.pane.composerFocused = true;
  h.pane.queue = [{ requestId: 'queued-one', prompt: '下一个步骤', status: 'queued', mode: 'followUp' }];
  h.pane.voiceInput = { taskId: source.id, busy: true, status: 'listening', seconds: 7, permissionRequired: false, levels: [0.4], levelAvailable: true };
  const queue = h.pane.queue, recording = h.pane.voiceInput;
  const beforeCalls = { dispose: h.calls.dispose, cancel: h.calls.cancel, dismiss: h.calls.dismiss };
  assert.match(oldSummary, /正在处理|执行过程/);

  locale.language = 'en'; h.pane.appLanguageRevision++; h.pane.onLanguageChanged(); h.flush();
  assert.equal(h.pane.task, source);
  assert.equal(source.messages, originalMessages);
  assert.equal(source.attachments, originalAttachments);
  assert.equal(source.draft, '用户草稿 stays exactly as written');
  assert.equal(source.status, 'running');
  assert.equal(h.pane.queue, queue);
  assert.equal(h.pane.voiceInput, recording);
  assert.equal(recording.status, 'listening');
  assert.equal(h.pane.displayedMessages.find(item => item.id === process.id), process);
  assert.equal(process.items[0], originalBlocks[0]);
  assert.equal(process.items.find(item => item.id === tool.id), tool);
  assert.equal(tool.expanded, true);
  assert.equal(process.filesExpanded, true);
  assert.match(process.summary, /Working|Execution/);
  assert.notEqual(process.summary, oldSummary);
  const translatedRows = mainRows(h);
  assert.deepEqual(translatedRows.map(row => row.id), originalRows.map(row => row.id));
  originalRows.forEach((row, index) => assert.equal(translatedRows[index], row));
  assert.equal(h.pane.readingAnchorId, readingId);
  assert.equal(h.pane.readingAnchorOffset, readingOffset);
  assert.equal(h.scroller.offset, paneOffset);
  assert.equal(h.pane.followLatest, false);
  assert.equal(h.pane.modelPickerOpen, true); assert.equal(h.pane.queueModeOpen, true);
  assert.equal(h.pane.composerFocused, true);
  assert.deepEqual({ dispose: h.calls.dispose, cancel: h.calls.cancel, dismiss: h.calls.dismiss }, beforeCalls);

  locale.language = 'zh-CN'; h.pane.appLanguageRevision++; h.pane.onLanguageChanged(); h.flush();
  assert.equal(process.summary, oldSummary);
  assert.equal(h.pane.readingAnchorId, readingId); assert.equal(h.scroller.offset, paneOffset);
});

test('language changes invalidate localized fallback navigation labels while keeping native anchor identities', () => {
  const locale = { language: 'zh-CN' }, h = harness(locale);
  const source = { id: 'empty-label', status: 'idle', draft: 'keep', messages: [{ id: 'empty-user', role: 'user', text: '', time: '10:00' }] };
  h.open(source); h.flush();
  const before = plain(h.pane.anchors);
  assert.equal(before[0].label, zh('chat_new_message'));
  locale.language = 'en'; h.pane.appLanguageRevision++; h.pane.onLanguageChanged(); h.flush();
  assert.equal(h.pane.anchors[0].label, 'New message');
  assert.equal(h.pane.anchors[0].id, before[0].id);
  assert.equal(h.pane.anchors[0].messageId, before[0].messageId);
  assert.equal(source.draft, 'keep');
});

for (const status of ['failed', 'interrupted']) test(`${status} reply and composer use guarded continuation with persistent inline errors`, async () => {
 const h = harness(), pane = h.pane; h.open(task('recovery', 1)); h.flush();
 pane.agentConnected = true; pane.capabilities = ['runs.recover']; pane.failedRun = status === 'failed'; pane.interrupted = status === 'interrupted';
 let count = 0, reject; pane.onContinue = () => { count++; return new Promise((_resolve, fail) => { reject = fail; }); };
 assert.equal(pane.primaryContinue(), true); assert.equal(pane.primaryCanSend(), true);
 const pending = pane.continueExecution(); await pane.continueExecution(); pane.primarySend();
 assert.equal(count, 1); reject(Error('Recovery unavailable')); await pending;
 assert.equal(pane.recoveryError, 'Recovery unavailable'); assert.equal(pane.recovering, false);
 pane.historyWidth = 400; pane.onTaskChanged(); assert.equal(pane.recoveryError, 'Recovery unavailable');
 pane.task.draft = 'keep draft'; pane.task.attachments = [{ id: 'picture', name: 'photo.png' }];
 assert.equal(pane.primaryContinue(), false); pane.onContinue = async () => { count++; };
 await pane.continueExecution(); assert.equal(count, 2); assert.equal(pane.recoveryError, '');
 assert.equal(pane.task.draft, 'keep draft'); assert.equal(pane.task.attachments.length, 1);
 for (const key of ['agentBusy', 'contextChanging', 'recoveryBlocked']) { pane[key] = true; await pane.continueExecution(); assert.equal(count, 2); pane[key] = false; }
 pane.capabilities = []; await pane.continueExecution(); assert.equal(count, 2);
 pane.capabilities = ['runs.recover']; pane.history = { after: 'older', total: 3, revision: '1' }; await pane.continueExecution(); assert.equal(count, 2);
 pane.history = undefined; pane.agentConnected = false; await pane.continueExecution(); assert.equal(count, 2);
});

test('cached final answers remain visible during connection and status refresh instead of becoming live process output', () => {
  const h=harness(), p=h.pane;
  const source=task('cached-final',1);
  source.messages[1].content=[{type:'toolCall',toolCallId:'tool',toolName:'read',status:'completed'},
    {type:'text',text:'The saved final answer'}];
  source.messages[1].text='The saved final answer';
  p.agentConnected=false; p.agentBusy=true; p.agentStatePending=true;
  h.open(source);
  assert.equal(p.running(),false);
  assert.ok(p.displayedMessages.some(m=>m.kind==='message'&&m.text==='The saved final answer'));
  assert.equal(p.displayedMessages.some(m=>m.kind==='process'&&m.running),false);
  p.task.status='running'; p.agentRunning=true; p.agentRunning=true; p.agentConnected=true;
  p.onExecutionStateChanged();
  assert.equal(p.running(),false,'an unconfirmed cached run is not live execution');
  assert.ok(p.displayedMessages.some(m=>m.kind==='message'&&m.text==='The saved final answer'));
  p.agentRunning=false; p.agentStatePending=false; p.agentBusy=false; p.onExecutionStateChanged();
  assert.equal(p.running(),false,'persisted task status cannot override the authoritative idle state');
  assert.ok(p.displayedMessages.some(m=>m.kind==='message'&&m.text==='The saved final answer'));
});

test('confirmed execution changes rebuild the tail without requiring a task message mutation', () => {
  const h=harness(), p=h.pane, source=task('live-tail',1);
  source.messages[1].content=[{type:'toolCall',toolCallId:'tool',toolName:'read',status:'completed'},
    {type:'text',text:'Current output'}];
  source.messages[1].text='Current output';
  h.open(source); p.agentConnected=true; p.agentRunning=true; p.onExecutionStateChanged();
  assert.equal(p.running(),true);
  assert.equal(p.displayedMessages.some(m=>m.kind==='message'&&m.role==='assistant'),false);
  assert.ok(p.displayedMessages.some(m=>m.kind==='process'&&m.running));
  p.agentRunning=false; p.onExecutionStateChanged();
  assert.ok(p.displayedMessages.some(m=>m.kind==='message'&&m.text==='Current output'));
  assert.equal(p.displayedMessages.some(m=>m.kind==='process'&&m.running),false);
});

test('automatic connection progress stays in the composer while errors and required setup remain actionable', () => {
  const h=harness(),p=h.pane;h.open();
  p.accounts=[{id:'a',provider:'deepseek'}];p.agentConnected=false;p.agentConnectionBusy=true;
  assert.equal(p.showConnectionFeedback(),false);
  p.agentRemoteSetup=true;assert.equal(p.showConnectionFeedback(),true);p.agentRemoteSetup=false;
  p.agentNeedsInteraction=true;assert.equal(p.showConnectionFeedback(),true);p.agentNeedsInteraction=false;
  p.agentConnectionBusy=false;p.agentError='Connection failed';assert.equal(p.showConnectionFeedback(),true);
  p.agentConnected=true;p.agentError='';assert.equal(p.showConnectionFeedback(),false);
  p.accounts=[];assert.equal(p.showConnectionFeedback(),true);
});

test('only an identical run error at the current failed tail is suppressed above the composer', () => {
  const h = harness();
  const source = task('duplicate', 1);
  Object.assign(source.messages.at(-1), { status: 'failed', error: 'HTTP 503' });
  h.pane.failedRun = true;
  h.open(source); h.flush();
  Object.assign(h.pane, { agentConnected: true, agentError: 'HTTP 503', agentErrorKind: 'run', agentStatePending: false });
  assert.equal(h.pane.connectionError(), '');
  for (const agentErrorKind of ['auth', 'connection']) {
    h.pane.agentErrorKind = agentErrorKind;
    assert.equal(h.pane.connectionError(), 'HTTP 503');
  }
  Object.assign(h.pane, { agentErrorKind: 'run', history: { after: 'v2' } });
  assert.equal(h.pane.connectionError(), 'HTTP 503');
  Object.assign(h.pane, { history: undefined, agentError: 'later failure' });
  assert.equal(h.pane.connectionError(), 'later failure');
});

test('rewrite has the correct send action at both widths and is separate from a new fork', () => {
  const { pane } = harness();
  pane.task = task('rewrite', 1);
  pane.task.forkDraft = { editing: true, messageId: pane.task.messages[0].id, entryId: '2' };
  for (const width of [310, 800]) {
    pane.historyWidth = width;
    assert.equal(pane.primaryActionLabel(), zh('chat_resend_edit'));
    assert.equal(pane.showResendLabel(), width === 800);
  }
  pane.task.forkDraft = undefined;
  pane.capabilities = ['session.fork']; pane.agentConnected = true;
  const input = { ...pane.task.messages[0], piEntryId: '2' };
  assert.equal(pane.canFork(input), true);
  pane.task.scope = 'global'; assert.equal(pane.canFork(input), false);
  pane.task.scope = 'project'; pane.task.workspace = {}; assert.equal(pane.canFork(input), false);
});
