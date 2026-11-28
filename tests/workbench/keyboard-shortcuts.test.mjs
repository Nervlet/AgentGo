import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { loadEts, runEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { KeyCode as K, KeyType, keyEvent } from '../helpers/key-events.mjs';
import { harness, fixture, model } from '../helpers/workbench-harness.mjs';
const keyboard = () => loadEts('entry/src/main/ets/shared/model/AppKeyboard.ets', { '@kit.InputKit': { KeyCode: K } });
const press = (index, code, modifiers) => {
  const result = index.handleShortcut(keyEvent(code, modifiers));
  index.handleShortcut(keyEvent(code, [], KeyType.Up));
  return result;
};

test('application chords preserve terminal and editor input while explicit panel chords remain available', () => {
  const { appShortcut, submitShortcut } = keyboard();
  for (const scope of ['terminal', 'editor']) {
    assert.equal(appShortcut(keyEvent(K.KEYCODE_N, ['Ctrl']), scope), '');
    assert.equal(appShortcut(keyEvent(K.KEYCODE_K, ['Ctrl']), scope), '');
    assert.equal(appShortcut(keyEvent(K.KEYCODE_C, ['Ctrl']), scope), '');
    assert.equal(appShortcut(keyEvent(K.KEYCODE_L, ['Ctrl']), scope), '');
    assert.equal(appShortcut(keyEvent(K.KEYCODE_B, ['Ctrl', 'Shift']), scope), 'sidebar');
  }
  assert.equal(appShortcut(keyEvent(K.KEYCODE_N, ['Ctrl']), 'composer'), 'new');
  assert.equal(appShortcut(keyEvent(K.KEYCODE_N, ['Ctrl', 'Shift']), 'terminal'), 'global');
  assert.equal(appShortcut(keyEvent(K.KEYCODE_N, ['Ctrl', 'Alt']), ''), '');
  assert.equal(appShortcut(keyEvent(K.KEYCODE_N, ['Ctrl'], KeyType.Down, 1), ''), '');
  assert.equal(submitShortcut(keyEvent(K.KEYCODE_ENTER, ['Ctrl'])), true);
  assert.equal(submitShortcut(keyEvent(K.KEYCODE_ENTER)), false);
  assert.equal(submitShortcut(keyEvent(K.KEYCODE_ENTER, ['Ctrl', 'Shift'])), false);
});

test('late blur and unmount callbacks cannot clear another field focus; held shortcuts run once per physical press', () => {
  const { AppKeyboardFocus: focus, ShortcutKeyLatch } = keyboard();
  const terminal = focus.nextOwner(), composer = focus.nextOwner();
  focus.claim(terminal, 'terminal'); focus.claim(composer, 'composer'); focus.release(terminal);
  assert.equal(focus.scope(), 'composer'); focus.release(composer); assert.equal(focus.scope(), '');
  const keys = new ShortcutKeyLatch();
  assert.equal(keys.press(K.KEYCODE_N), true); assert.equal(keys.press(K.KEYCODE_N), false);
  assert.equal(keys.release(K.KEYCODE_N), true); assert.equal(keys.press(K.KEYCODE_N), true);
  keys.clear(); assert.equal(keys.press(K.KEYCODE_N), true);
});

test('real workbench routing keeps new-chat context, ignores repeats and does not consume terminal Escape', () => {
  const keys = keyboard();
  const h = harness(false, { '../shared/model/AppKeyboard': keys }); h.open(fixture());
  let created = 0, global = 0;
  h.index.openNewConversation = () => created++;
  h.index.openGlobalTask = () => global++;
  assert.equal(h.index.handleShortcut(keyEvent(K.KEYCODE_N, ['Ctrl'])), true);
  assert.equal(h.index.handleShortcut(keyEvent(K.KEYCODE_N, ['Ctrl'])), true);
  assert.equal(created, 1);
  assert.equal(h.index.handleShortcut(keyEvent(K.KEYCODE_N)), true, 'held action keys do not leak into the new input after Ctrl is released');
  h.index.handleShortcut(keyEvent(K.KEYCODE_N, [], KeyType.Up));
  press(h.index, K.KEYCODE_N, ['Ctrl', 'Shift']); assert.equal(global, 1);
  const owner = keys.AppKeyboardFocus.nextOwner(); keys.AppKeyboardFocus.claim(owner, 'terminal');
  assert.equal(press(h.index, K.KEYCODE_N, ['Ctrl']), false);
  assert.equal(press(h.index, K.KEYCODE_K, ['Ctrl']), false);
  assert.equal(press(h.index, K.KEYCODE_ESCAPE, []), false);
  assert.equal(created, 1); assert.equal(h.calls.closes.length, 0);
  keys.AppKeyboardFocus.release(owner);
  h.index.workbenchForeground = false;
  assert.equal(press(h.index, K.KEYCODE_N, ['Ctrl']), false);
});

test('an image modal keeps workbench shortcuts from navigating or touching session drafts and SSH', () => {
  const h = harness(); h.open(fixture());
  h.index.task().draft = 'Keep this draft';
  const selected = h.index.selectedTaskId;
  const before = JSON.stringify(h.index.snapshot());
  h.index.imagePreviewActive = true;
  for (const [code, modifiers] of [[K.KEYCODE_N, ['Ctrl']], [K.KEYCODE_COMMA, ['Ctrl']], [K.KEYCODE_ESCAPE, []]]) {
    assert.equal(press(h.index, code, modifiers), false);
  }
  assert.equal(h.index.selectedTaskId, selected); assert.equal(JSON.stringify(h.index.snapshot()), before);
  assert.equal(h.calls.closes.length, 0); assert.equal(h.calls.disconnects.length, 0); assert.equal(h.calls.agentSends.length, 0);
});

test('Escape closes quick switch without sending input or changing the selected session', () => {
  const h = harness(); h.open(fixture());
  const selected = h.index.selectedTaskId;
  h.index.quickSwitchOpen = true; h.index.restoreShortcutFocus = () => {};
  assert.equal(press(h.index, K.KEYCODE_ESCAPE, []), true);
  assert.equal(h.index.quickSwitchOpen, false); assert.equal(h.index.selectedTaskId, selected);
  assert.equal(h.calls.agentSends.length, 0);
});

test('composer Ctrl+Enter uses its existing send callback once, preserving IME composition and ordinary newlines', () => {
  const source = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/ComposerTextArea.ets', import.meta.url), 'utf8');
  const module = { exports: {} };
  runEts(compileArkUIController(source, 'ComposerTextArea'), { exports: module.exports, TextAreaController: class {},
    require(name) { if (name.endsWith('/AppAppearance')) return { defaultAppAppearance: () => ({ theme: 'system' }) }; throw Error(name); } });
  const page = new module.exports.ComposerTextArea(); page.taskId = 'draft';
  const sent = []; page.onSubmit = id => sent.push(id);
  assert.equal(page.handleKey(keyEvent(K.KEYCODE_ENTER)), false);
  page.composing = true; assert.equal(page.handleKey(keyEvent(K.KEYCODE_ENTER, ['Ctrl'])), false);
  page.composing = false;
  assert.equal(page.handleKey(keyEvent(K.KEYCODE_ENTER, ['Ctrl'])), true);
  page.handleKey(keyEvent(K.KEYCODE_ENTER, ['Ctrl'])); assert.deepEqual(sent, ['draft']);
  page.handleKey(keyEvent(K.KEYCODE_ENTER, [], KeyType.Up));
  page.readOnly = true; assert.equal(page.handleKey(keyEvent(K.KEYCODE_ENTER, ['Ctrl'])), false);
  page.readOnly = false;
  assert.equal(page.handleKey(keyEvent(K.KEYCODE_TAB)), false, 'keep ordinary focus navigation without a suggestion');
  page.suggestion = 'Run the tests';
  const accepted = [];
  page.onAcceptSuggestion = (id, text) => accepted.push({ id, text });
  assert.equal(page.handleKey(keyEvent(K.KEYCODE_TAB, ['Shift'])), false);
  page.composing = true; assert.equal(page.handleKey(keyEvent(K.KEYCODE_TAB)), false);
  page.composing = false; page.value = 'existing draft'; assert.equal(page.handleKey(keyEvent(K.KEYCODE_TAB)), false);
  page.value = '';
  assert.equal(page.handleKey(keyEvent(K.KEYCODE_TAB)), true);
  assert.equal(page.handleKey(keyEvent(K.KEYCODE_TAB)), true, 'held Tab is consumed but does not accept twice');
  assert.deepEqual(accepted, [{ id: 'draft', text: 'Run the tests' }]);
  assert.deepEqual(sent, ['draft'], 'acceptance did not submit');
});

test('quick switch searches machine, project and chat context, keeps recency and never mutates the source state', () => {
  const { quickSwitchItems } = loadEts('entry/src/main/ets/features/projects/model/QuickSwitch.ets', { '../../../core/workspace/WorkbenchModels': model });
  const f = fixture(); f.tasks[0].messages = [{ id: 'm', role: 'user', text: 'work' }];
  const local = model.newGlobalTask(); local.title = 'Local work'; f.tasks.push(local);
  const before = JSON.stringify(f);
  const list = (query = '', filter = '') => quickSwitchItems(f.hosts, f.projects, f.tasks, [f.tasks[1].id, f.tasks[0].id], query, filter, 'This device', 'New global chat');
  assert.equal(list()[0].targetId, f.tasks[1].id);
  assert.ok(list('Dev Project').some(row => row.kind === 'project'));
  assert.ok(list('dev.local').some(row => row.kind === 'host'));
  assert.ok(list('', 'local').every(row => row.hostId === 'local'));
  assert.ok(list('', f.hosts[0].id).every(row => row.hostId === f.hosts[0].id));
  assert.equal(list('no match at all').length, 0);
  assert.equal(JSON.stringify(f), before);
  f.hosts[0].removed = true;
  assert.ok(list().every(row => row.kind !== 'host' && row.kind !== 'project' && (row.kind !== 'task' || row.hostId === 'local')));
});

test('quick switch keyboard navigation preserves its query across reflow, drills into machines without connecting and guards IME Enter', () => {
  const f = fixture();
  const quick = loadEts('entry/src/main/ets/features/projects/model/QuickSwitch.ets', { '../../../core/workspace/WorkbenchModels': model });
  const module = { exports: {} };
  const source = readFileSync(new URL('../../entry/src/main/ets/features/projects/components/QuickSwitcher.ets', import.meta.url), 'utf8');
  const positions = [];
  runEts(compileArkUIController(source, 'QuickSwitcher'), { exports: module.exports,
    ListScroller: class { scrollToIndex(index) { positions.push(index); } },
    __nativeDependencies: { '../model/QuickSwitch': quick } });
  const p = new module.exports.QuickSwitcher(); p.hosts = f.hosts; p.projects = f.projects; p.tasks = f.tasks;
  p.focusSearch = () => {}; p.searchFocused = true;
  const chosen = []; p.onChoose = item => chosen.push(item);
  p.choose(p.items().find(row => row.kind === 'host'));
  assert.equal(p.hostFilter, f.hosts[0].id); assert.equal(chosen.length, 0);
  p.changed('Task');
  p.handleKey(keyEvent(K.KEYCODE_DPAD_DOWN)); assert.equal(p.selected, 1);
  p.viewportWidth = 280; p.viewportHeight = 300;
  assert.equal(p.query, 'Task'); assert.equal(p.selected, 1);
  const selectedId = p.items()[p.selected].id; p.mounted = true;
  p.recent = [f.tasks[1].id, f.tasks[0].id]; p.entriesChanged();
  assert.equal(p.items()[p.selected].id, selectedId, 'live result changes retain the selected identity');
  p.composing = true;
  assert.equal(p.handleKey(keyEvent(K.KEYCODE_ENTER)), false); assert.equal(chosen.length, 0);
  p.composing = false;
  p.handleKey(keyEvent(K.KEYCODE_ENTER)); p.handleKey(keyEvent(K.KEYCODE_ENTER));
  assert.equal(chosen.length, 1); assert.equal(chosen[0].kind, 'task');
  p.handleKey(keyEvent(K.KEYCODE_ENTER, [], KeyType.Up)); p.searchFocused = false;
  assert.equal(p.handleKey(keyEvent(K.KEYCODE_ENTER)), false, 'native close/back buttons keep their own Enter action');
  assert.ok(positions.includes(1));
});
