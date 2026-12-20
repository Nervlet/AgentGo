import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { loadEts, runEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { KeyCode as K, KeyType, keyEvent } from '../helpers/key-events.mjs';
import { harness, fixture, model, touchWorkbench } from '../helpers/workbench-harness.mjs';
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
    __nativeDependencies: { '../model/QuickSwitch': quick, '../../../core/workspace/WorkbenchModels': model } });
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

test('the in-pane tool picker has one new-terminal action and only handles available bare keys', () => {
  const module = { exports: {} };
  const source = readFileSync(new URL('../../entry/src/main/ets/features/workbench/components/WorkbenchToolPicker.ets', import.meta.url), 'utf8');
  const codes = { ...K, KEYCODE_D: 2020, KEYCODE_F: 2022, KEYCODE_G: 2023, KEYCODE_P: 2032, KEYCODE_S: 2035, KEYCODE_T: 2036 };
  runEts(compileArkUIController(source, 'WorkbenchToolPicker'), { exports: module.exports,
    __nativeDependencies: { '@kit.InputKit': { KeyCode: codes }, '../../../core/workspace/WorkbenchModels': model } });
  const picker = new module.exports.WorkbenchToolPicker();
  const actions = [];
  picker.onAdd = (tool, create) => actions.push([tool, create]);
  const tools = () => Array.from(picker.tools(), tool => tool.kind);
  assert.deepEqual(tools(), ['tree', 'side-chat']);
  assert.equal(picker.handleKey(keyEvent(codes.KEYCODE_T)), false);
  picker.browser = true;
  assert.deepEqual(tools(), ['browser', 'tree', 'side-chat']);
  picker.browser = false;
  picker.remote = true;
  assert.deepEqual(tools(), ['terminal', 'tree', 'diff', 'git', 'ports', 'side-chat']);
  picker.browser = true;
  assert.deepEqual(tools(), ['browser', 'terminal', 'tree', 'diff', 'git', 'ports', 'side-chat']);
  assert.deepEqual(tools().map(model.workbenchToolIcon), ['globe', 'terminal-square', 'files', 'diff', 'branch', 'link', 'messages']);
  picker.browser = false;
  assert.equal(picker.handleKey(keyEvent(K.KEYCODE_B)), false);
  for (const mod of ['Ctrl', 'Alt', 'Shift']) assert.equal(picker.handleKey(keyEvent(codes.KEYCODE_F, [mod])), false);
  assert.equal(picker.handleKey(keyEvent(codes.KEYCODE_F, [], KeyType.Down, 1)), false);
  for (const key of ['T', 'F', 'D', 'G', 'P', 'S']) {
    assert.equal(picker.handleKey(keyEvent(codes['KEYCODE_' + key])), true);
    picker.handleKey(keyEvent(codes['KEYCODE_' + key], [], KeyType.Up));
  }
  assert.deepEqual(actions, tools().map(kind => [kind, kind === 'terminal']));
  picker.activeKind = 'terminal';
  picker.activeId = 'two';
  assert.equal(picker.title('terminal'), '新建终端');
  picker.handleKey(keyEvent(codes.KEYCODE_T));
  assert.deepEqual(actions.at(-1), ['terminal', true]);
  assert.doesNotMatch(source, /terminal-select-|terminalGroup|this\.terminals/);
});

test('Escape and back dismiss the picker before the original tab even in fullscreen and after resizing', () => {
  const h = touchWorkbench();
  const f = fixture();
  f.workspaces[0] = model.addTool(f.workspaces[0], 'terminal');
  h.open(f);
  const index = h.index;
  index.restoreWorkspace();
  index.setDraft('draft with an open terminal');
  const terminal = index.workspace().activeTabId;
  const ids = JSON.stringify(index.toolIds);
  const frames = [];
  index.shortcutFrame.request = (_, callback) => frames.push(callback);
  const focus = [];
  index.getUIContext = () => ({ getFocusController: () => ({ clearFocus() {}, requestFocus(id) { focus.push(id); } }) });
  index.toggleToolPicker();
  frames.shift()();
  assert.deepEqual(focus, ['surface-tree']);
  index.updateViewportWidth(400);
  index.updateViewportWidth(1000);
  assert.equal(index.toolPickerOpen, true);
  assert.equal(press(index, K.KEYCODE_ESCAPE, []), true);
  assert.equal(index.toolPickerOpen, false);
  assert.equal(index.terminalFocusTarget, terminal);
  index.toggleToolPicker();
  index.toggleToolFullscreen();
  assert.equal(index.onBackPress(), true);
  assert.equal(index.toolPickerOpen, false);
  assert.equal(index.toolFullscreen(), true);
  frames.shift()();
  assert.deepEqual(focus, ['surface-tree'], 'late picker focus is cancelled after returning to the tab');
  assert.equal(JSON.stringify(index.toolIds), ids);
  assert.equal(index.workspace().activeTabId, terminal);
  assert.equal(index.task().draft, 'draft with an open terminal');
  assert.deepEqual([h.calls.closes, h.calls.disconnects, h.calls.writes, h.calls.connects], [[], [], [], []]);
});

test('quick switch omits terminal commands and sessions but still finds matching chat titles and other tools', () => {
  const h = touchWorkbench();
  const f = fixture();
  f.workspaces[0] = model.addTool(model.addTool(f.workspaces[0], 'terminal'), 'terminal');
  h.open(f);
  const index = h.index;
  const module = { exports: {} };
  const source = readFileSync(new URL('../../entry/src/main/ets/features/projects/components/QuickSwitcher.ets', import.meta.url), 'utf8');
  const quick = loadEts('entry/src/main/ets/features/projects/model/QuickSwitch.ets', { '../../../core/workspace/WorkbenchModels': model });
  runEts(compileArkUIController(source, 'QuickSwitcher'), { exports: module.exports, ListScroller: class {},
    __nativeDependencies: { '../model/QuickSwitch': quick, '../../../core/workspace/WorkbenchModels': model } });
  const picker = new module.exports.QuickSwitcher();
  picker.taskId = index.selectedTaskId;
  picker.tools = model.toolRailEntries(true, true);
  for (const query of ['terminal', 'TERMINAL', '终端', '终端 1']) {
    picker.changed(query);
    assert.equal(picker.entries.length, 0);
  }
  picker.changed('git');
  assert.ok(picker.entries.some(item => item.tool === 'git'));
  picker.hosts = f.hosts;
  picker.projects = f.projects;
  picker.tasks = [{ ...f.tasks[0], title: '终端配色', titleSource: 'manual' }];
  picker.changed('终端');
  assert.deepEqual(Array.from(picker.entries, row => row.kind), ['task']);
  const before = index.workspace().tabs.length;
  index.chooseQuickSwitch({ kind: 'tool', tool: 'terminal', targetId: index.selectedTaskId });
  assert.equal(index.workspace().tabs.length, before);
  assert.deepEqual([h.calls.connects, h.calls.closes, h.calls.disconnects], [[], [], []]);
  const anchor = picker.panelTop();
  picker.changed('impossible match');
  assert.equal(picker.panelTop(), anchor);
  assert.ok(picker.panelHeight() < 130);
  picker.viewportHeight = 230;
  assert.ok(picker.panelHeight() + picker.panelTop() <= picker.viewportHeight);
  assert.equal(picker.showHints(), false);
});
