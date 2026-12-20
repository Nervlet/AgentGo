import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
const models = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const management = loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': models });
const navigation = loadEts('entry/src/main/ets/features/projects/model/ProjectNavigation.ets', { '../../../core/workspace/WorkbenchModels': models });
const activity = loadEts('entry/src/main/ets/core/workspace/SessionActivity.ets');
const metrics = loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets');
const menu = loadEts('entry/src/main/ets/features/projects/model/SessionMenu.ets', { '../../../core/workspace/WorkbenchModels': models });
const { ApplicationWorkbench } = loadEts('entry/src/main/ets/core/application/ApplicationWorkbench.ets', { '../workspace/WorkbenchModels': models });
const source = readFileSync(new URL('../../entry/src/main/ets/features/projects/components/ProjectNavigation.ets', import.meta.url), 'utf8');
const code = compileArkUIController(source, 'ProjectNavigation');
const tick = () => new Promise(setImmediate);
function harness(locale = { language: 'zh-CN' }) {
  const calls = [], result = { exports: {} };
  runEts(code, { __testLocaleState: locale, exports: result.exports, ListScroller: class { closeAllSwipeActions() { calls.push(['closeSwipe']); } },
    require(name) {
      if (name === '@kit.ArkUI') return { SymbolGlyphModifier: class {
        constructor(symbol) { this.symbol = symbol; }
        fontSize(size) { this.size = size; return this; }
        fontColor(colors) { this.colors = colors; return this; }
      } };
      if (name === '../model/SessionMenu') return menu;
      if (name === '../../../shared/model/Haptics') return { haptic: kind => calls.push(['haptic', kind]) };
      if (name === '../../../core/workspace/WorkbenchModels') return models;
      if (name === '../../../shared/model/ComponentMetrics') return metrics;
      assert.equal(name, '../../../core/workspace/SessionActivity'); return activity;
    } });
  const view = new result.exports.ProjectNavigation();
  const host = { id: 'host', name: 'Machine' };
  const project = models.bindProjectLocation(models.newProject('Project'), host, '/work');
  const state = models.emptyWorkbench(); state.hosts = [host]; state.projects = [project];
  state.tasks = [models.newProjectTask(project, project.locations[0], host, 'Project task'), models.newGlobalTask()];
  state.tasks.forEach((t, i) => { t.messages = [{ id: 'u' + i, role: 'user', text: 'question', time: 'now' }]; t.pinned = false; });
  state.selectedTaskId = state.tasks[0].id;
  state.projectNavigation = { collapsedHostIds: [], collapsedProjectIds: [], recentTaskIds: state.tasks.map(t => t.id) };
  const apply = next => {
    view.rows = navigation.sidebarNavigationRows(next.hosts, next.projects, next.tasks, next.projectNavigation);
    view.selectedTaskId = next.selectedTaskId;
  };
  view.onSetPinned = (task, pinned) => calls.push(['pin', task, pinned]);
  view.onSelectTask = (task, shortcut) => calls.push(['select', task, shortcut]);
  view.onArchiveTask = task => calls.push(['archive', task]);
  view.onSessionCommand = (id, command) => calls.push([command, id]);
  apply(state);
  // Models the $$ getter contract; native ArkUI rendering still requires device acceptance.
  const binding = id => ({ id, get row() { return view.currentRow(id); } });
  return { view, state, apply, binding, calls };
}

test('sidebar host rows omit the device-only badge but retain saved names and removed status', () => {
  const locale = { language: 'zh-CN' }, { view, state } = harness(locale);
  const host = { ...state.hosts[0], name: '融合开发引擎', localEnvironment: 'linux' };
  const ordinary = { ...host, localEnvironment: undefined };
  for (const language of ['zh-CN', 'en']) {
    locale.language = language; view.appLanguageRevision++;
    assert.equal(view.hostActionLabel(host, 0), view.hostActionLabel(ordinary, 0));
    assert.ok(view.hostActionLabel(host, 0).startsWith(host.name));
    assert.notEqual(view.hostActionLabel({ ...host, removed: true }, 0), view.hostActionLabel(host, 0));
  }
  assert.doesNotMatch(source, /settings_only_this_device/);
});

test('retained recent/project/global row bindings follow immutable pin/unpin updates without changing their keys', () => {
  const h = harness(); let state = h.state;
  const bindings = h.view.rows.filter(r => r.task).map(r => h.binding(r.id));
  const keys = bindings.map(b => b.id), selected = state.selectedTaskId, originals = state.tasks.slice();
  for (const pinned of [true, false, true, false]) {
    for (const task of state.tasks) state = management.setTaskPinned(state, task.id, pinned);
    h.apply(state);
    for (const b of bindings) {
      assert.equal(b.row.task.pinned, pinned);
      assert.equal(b.row.task, state.tasks.find(t => t.id === b.row.task.id));
    }
    assert.deepEqual(bindings.map(b => b.id), keys);
    assert.deepEqual(h.view.rows.filter(r => r.kind === 'task' || r.kind === 'recent-task').map(r => r.id), keys);
    assert.equal(h.view.pinnedCount(), pinned ? 2 : 0); assert.equal(state.selectedTaskId, selected);
  }
  assert.ok(originals.every(t => t.pinned === false));
});

test('existing click/swipe callbacks resolve current tasks and set explicit pin intent at every location', () => {
  const h = harness(), taskId = h.state.tasks[0].id;
  const invokeRecent = () => h.view.taskAction('recent-task-' + taskId, 'pin');
  const pinned = management.setTaskPinned(h.state, taskId, true); h.apply(pinned);
  for (const prefix of ['recent-task-', 'task-', 'pinned-task-']) {
    h.view.taskAction(prefix + taskId, 'pin');
    assert.equal(h.calls.at(-1)[1], pinned.tasks[0]); assert.equal(h.calls.at(-1)[2], false);
  }
  h.apply(management.setTaskPinned(pinned, taskId, false)); invokeRecent();
  assert.equal(h.calls.at(-1)[2], true); assert.notEqual(h.calls.at(-1)[1], h.state.tasks[0]);
  h.view.taskAction('task-' + taskId, 'unpin'); assert.equal(h.calls.at(-1)[2], false, 'unpin is never an implicit toggle');
});

test('deleted or hidden shortcuts ignore late actions; busy mutation controls do not prevent normal selection', () => {
  const h = harness(), id = h.state.tasks[0].id;
  h.apply(management.setTaskPinned(h.state, id, true));
  h.view.actionBusy = true;
  for (const action of ['pin', 'unpin', 'archive']) h.view.taskAction('pinned-task-' + id, action);
  assert.equal(h.calls.length, 0);
  h.view.taskAction('recent-task-' + id, 'select'); assert.equal(h.calls.at(-1)[0], 'select'); assert.equal(h.calls.at(-1)[2], 'recent');
  h.view.actionBusy = false; h.apply(h.state); h.calls.length = 0;
  for (const action of ['pin', 'unpin', 'archive', 'select', 'rename']) h.view.taskAction('pinned-task-' + id, action);
  assert.equal(h.calls.length, 0);
  h.apply(management.setTaskArchived(h.state, id, true));
  h.view.taskAction('recent-task-' + id, 'pin'); h.view.taskAction('task-' + id, 'archive'); assert.equal(h.calls.length, 0);
});

test('current row cache is invalidated for replacements and observed in-place array updates', () => {
  const h = harness(), id = 'task-' + h.state.tasks[0].id;
  const old = h.view.currentRow(id); const index = h.view.rows.findIndex(r => r.id === id);
  h.view.rows[index] = { ...old, task: { ...old.task, pinned: true } }; h.view.invalidateRows();
  assert.equal(h.view.currentRow(id).task.pinned, true);
  h.view.rows = []; assert.equal(h.view.currentRow(id), undefined);
});

test('title, shortcut context and unread changes use the same current binding, without reordering recent entries', () => {
  const h = harness(), id = h.state.tasks[0].id, retained = h.binding('recent-task-' + id);
  let next = management.renameTask(h.state, id, 'Renamed'); next = management.renameProject(next, next.projects[0].id, 'Renamed project');
  next = { ...next, hosts: [{ ...next.hosts[0], name: 'Renamed machine' }], tasks: next.tasks.map(t => t.id === id ? { ...t, unreadReplyId: 'answer' } : t) };
  h.apply(next); assert.equal(retained.row.task.title, 'Renamed'); assert.equal(retained.row.task.unreadReplyId, 'answer');
  assert.equal(h.view.taskContext(retained.row), 'Renamed machine · Renamed project');
  assert.match(h.view.statusDescription(retained.row.task), /新回复/);
  h.view.taskAction(retained.id, 'rename'); assert.deepEqual(h.calls.at(-1), ['rename', next.tasks[0].id]);
  assert.deepEqual(next.projectNavigation.recentTaskIds, h.state.projectNavigation.recentTaskIds);
});

test('real workbench optimistic updates and failed-save rollback refresh all retained bindings', async () => {
  const h = harness(); let rejectSave;
  const store = new ApplicationWorkbench({ load: async () => h.state, save: () => new Promise((_resolve, reject) => { rejectSave = reject; }) });
  store.subscribe(h.apply); await store.load();
  const bindings = h.view.rows.filter(r => r.task?.id === h.state.tasks[0].id).map(r => h.binding(r.id));
  const before = store.snapshot(), pending = store.commit(before, management.setTaskPinned(before, before.tasks[0].id, true));
  const rejected = assert.rejects(pending, /disk full/); await tick();
  assert.ok(bindings.every(b => b.row.task.pinned === true)); assert.equal(h.view.pinnedCount(), 1);
  rejectSave(Error('disk full')); await rejected;
  assert.ok(bindings.every(b => b.row.task.pinned === false)); assert.equal(h.view.pinnedCount(), 0);
  assert.equal(store.snapshot().selectedTaskId, h.state.selectedTaskId);
});

test('disclosure changes do not alter pin state, and detached scrollers cannot turn an unpin into a pin', () => {
  const h = harness(), id = h.state.tasks[0].id, pinned = management.setTaskPinned(h.state, id, true);
  for (const collapsed of [true, false]) {
    const next = { ...pinned, projectNavigation: { ...pinned.projectNavigation, pinnedCollapsed: collapsed, recentCollapsed: collapsed } };
    h.apply(next); assert.equal(h.view.currentRow('task-' + id).task.pinned, true); assert.equal(h.view.pinnedCount(), 1);
  }
  h.view.scroller.closeAllSwipeActions = () => { throw Error('detached'); };
  h.view.taskAction('pinned-task-' + id, 'unpin'); assert.equal(h.calls.at(-1)[0], 'pin'); assert.equal(h.calls.at(-1)[2], false);
});

// Regression: retained rows and open swipe menus captured old tasks without ArkUI's live builder proxy.
// The controller harness strips builders, so it cannot catch this binding failure by itself.
test('sidebar builders keep live task bindings and stable row identity', () => {
  assert.match(source, /@Builder private taskRow\(\$\$: NavigationRowBinding\)/);
  assert.match(source, /@Builder private taskActions\(\$\$: NavigationRowBinding\)/);
  assert.match(source, /this\.taskRow\(\{ id: row.id, row: this.currentRow\(row.id\) \}\)/);
  assert.match(source, /@Builder private taskSwipeActions\(id: string\)\s*\{\s*this.taskActions\(\{ id, row: this.currentRow\(id\) \}\)/);
  assert.match(source, /end: \(\) => \{ this.taskSwipeActions\(row.id\)/);
  assert.match(source, /\(row: ProjectNavigationRow\) => row.id\)/);
  assert.doesNotMatch(source, /this\.taskRow\(row.task|this\.taskActions\(row.task|onTogglePin\(task\)/);
});

test('secondary click and long press share a live row but present distinct menu surfaces', () => {
  assert.match(source, /@Builder private taskContextMenu\(id: string\)\s*\{\s*this.taskMenu\(\{ id, row: this.currentRow\(id\) \}\)/);
  // A direct builder call compiles to { builder }; a bare arrow function compiles unchanged and the
  // runtime silently shows no menu.
  assert.match(source, /\.bindContextMenu\(this.taskContextMenu\(\$\$.id\), ResponseType.RightClick/);
  assert.match(source, /LongPressGesture[\s\S]*?event.source !== SourceType.Mouse[\s\S]*?this.openSessionSheet\(\$\$.id\)/);
  assert.match(source, /\.bindSheet\(!!this.sheetRowId, this.sessionSheet,[\s\S]*?SheetType.BOTTOM/);
  assert.doesNotMatch(source, /\.bind(?:ContextMenu|Menu)\(\(\) =>/);
  assert.match(source, /this.taskAction\(row.id, entry.command\)/);
  assert.match(source, /this.sheetAction\(row.id, entry.command\)/);
});

test('a held row never selects on release, vibrates once, and a vanished target closes the sheet', () => {
  const { view, state, calls } = harness();
  const id = 'recent-task-' + state.tasks[1].id;
  view.openSessionSheet(id); view.openSessionSheet(id); view.taskAction(id, 'select');
  assert.deepEqual(calls, [['haptic', 'tap']]);
  view.sheetAction(id, 'copy');
  assert.equal(view.sheetCopy, true);
  view.sheetAction(id, 'copy-id');
  assert.equal(view.sheetRowId, '');
  assert.deepEqual(calls.at(-1), ['copy-id', state.tasks[1].id]);
  view.openSessionSheet(id);
  view.rows = []; view.invalidateRows(); view.sheetAction(id, 'archive');
  assert.equal(view.sheetRowId, '');
  assert.ok(!calls.some(([op]) => op === 'archive' || op === 'select'));
});

test('menu reflects the clicked row, running state, actual reply, source availability and project path', () => {
  const { view, state, calls } = harness();
  const row = view.currentRow('task-' + state.tasks[0].id);
  const commands = () => Array.from(view.menuGroups(row)).flatMap(group => Array.from(group.items, item => item.command));
  assert.deepEqual(commands(), ['pin', 'rename', 'new', 'copy', 'archive']);
  row.task.forkOrigin = { sourceTaskId: 'parent' };
  view.hasForkSource = task => task.forkOrigin.sourceTaskId === 'parent';
  row.task.messages.push({ role: 'assistant', text: 'done', status: 'completed', id: 'reply' });
  assert.deepEqual(commands(), ['pin', 'unread', 'rename', 'regenerate', 'source', 'new', 'copy', 'archive']);
  row.task.unreadReplyId = 'reply';
  assert.ok(commands().includes('read') && !commands().includes('unread'));
  row.task.status = 'running';
  for (const action of ['regenerate', 'archive']) view.taskAction(row.id, action);
  assert.deepEqual(calls, []);
  row.group.host.removed = true;
  assert.ok(!commands().includes('new') && !commands().includes('regenerate'));
  assert.deepEqual(Array.from(menu.sessionCopyItems(row.task), item => item.command), ['copy-title', 'copy-path', 'copy-id']);
  assert.deepEqual(Array.from(menu.sessionCopyItems(state.tasks[1]), item => item.command), ['copy-title', 'copy-id']);
});

test('unread requires a completed answer and never falls back to an earlier turn', () => {
  const task = models.newGlobalTask();
  const answer = { role: 'assistant', status: 'completed', text: 'answer', id: 'answer' };
  task.messages = [answer];
  assert.equal(menu.markableReply(task), answer.id);
  for (const last of [{ role: 'user' }, { status: 'failed' }, { status: 'streaming' }, { error: 'retry' },
    { content: [{ type: 'text', text: 'starting' }, { type: 'toolCall' }] }, { content: [{ type: 'thinking' }] }]) {
    task.messages = [answer, { ...answer, ...last }];
    assert.equal(menu.markableReply(task), '');
  }
  task.messages = [{ ...answer, text: '', content: [{ type: 'image', detailRef: 'image' }] }];
  assert.equal(menu.markableReply(task), answer.id);
});
