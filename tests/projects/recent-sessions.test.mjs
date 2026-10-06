import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const nav = loadEts('entry/src/main/ets/features/projects/model/ProjectNavigation.ets', { '../../../core/workspace/WorkbenchModels': model,
  '../../../core/workspace/SessionActivity': loadEts('entry/src/main/ets/core/workspace/SessionActivity.ets') });
const plain = value => JSON.parse(JSON.stringify(value));
const expanded = { collapsedHostIds: [], collapsedProjectIds: [] };
function fixture() {
  const hosts = ['a', 'b'].map(id => ({ id, name: 'Machine ' + id, hostname: id + '.local', port: 22, username: 'dev', authentication: 'privateKey' }));
  const projects = hosts.map(host => model.bindProjectLocation(model.newProject('Same project'), host, '/work'));
  const tasks = projects.map((project, i) => model.newProjectTask(project, project.locations[0], hosts[i], 'Same title'));
  tasks.push(model.newGlobalTask());
  tasks.forEach((task, i) => { task.messages = [{ id: 'u' + i, role: 'user', text: 'Question', time: '10:00' }]; });
  return { hosts, projects, tasks };
}

test('recent sessions unify project and global sessions in explicit visit order when messages carry no time', () => {
  const f = fixture(); const before = plain(f); let ids = [];
  for (const task of f.tasks) ids = nav.rememberRecentSession(ids, task.id, f.projects, f.tasks);
  ids = nav.rememberRecentSession(ids, f.tasks[0].id, f.projects, f.tasks);
  const rows = nav.recentSessionRows(f.hosts, f.projects, f.tasks, ids);
  assert.deepEqual(plain(rows.map(row => row.task.id)), [f.tasks[0].id, f.tasks[2].id, f.tasks[1].id]);
  assert.equal(rows[0].task, f.tasks[0]); assert.equal(rows[0].group.host, f.hosts[0]); assert.equal(rows[0].project, f.projects[0]);
  assert.equal(rows[1].group, undefined); assert.equal(rows[2].group.host, f.hosts[1]);
  assert.deepEqual(plain(f), before); assert.equal(nav.rememberRecentSession(ids, ids[0], f.projects, f.tasks), ids);
});

test('recent sessions list the newest conversation first, so revisiting an older session never promotes it', () => {
  const f = fixture();
  f.tasks[0].lastMessageAt = 3000; f.tasks[1].lastMessageAt = 1000; f.tasks[2].lastMessageAt = 2000;
  const visited = f.tasks.map(task => task.id);
  assert.deepEqual(plain(nav.recentSessionRows(f.hosts, f.projects, f.tasks, visited).map(row => row.task.id)),
    [f.tasks[0].id, f.tasks[2].id, f.tasks[1].id]);
  // Revisiting the oldest session only refreshes membership: the order still follows its last message.
  const revisited = nav.rememberRecentSession(visited, f.tasks[1].id, f.projects, f.tasks);
  assert.deepEqual(plain(revisited), [f.tasks[1].id, f.tasks[0].id, f.tasks[2].id]);
  assert.deepEqual(plain(nav.recentSessionRows(f.hosts, f.projects, f.tasks, revisited).map(row => row.task.id)),
    [f.tasks[0].id, f.tasks[2].id, f.tasks[1].id]);
  // A newer background reply moves its conversation up without rewriting the stored visit order.
  f.tasks[1].lastMessageAt = 4000;
  assert.deepEqual(plain(nav.recentSessionRows(f.hosts, f.projects, f.tasks, revisited).map(row => row.task.id)),
    [f.tasks[1].id, f.tasks[0].id, f.tasks[2].id]);
  assert.deepEqual(plain(revisited), [f.tasks[1].id, f.tasks[0].id, f.tasks[2].id]);
});

test('recent sessions without a message stamp fall back to their run start, then to visit order', () => {
  const f = fixture();
  f.tasks[0].agentRunStartedAt = 1000; f.tasks[1].agentRunStartedAt = 5000;
  f.tasks[2].lastMessageAt = 100; f.tasks[0].lastMessageAt = 200;
  assert.deepEqual(plain(nav.recentSessionRows(f.hosts, f.projects, f.tasks, f.tasks.map(task => task.id)).map(row => row.task.id)),
    [f.tasks[1].id, f.tasks[0].id, f.tasks[2].id]);
  for (const task of f.tasks) { task.lastMessageAt = 7000; task.agentRunStartedAt = undefined; }
  assert.deepEqual(plain(nav.recentSessionRows(f.hosts, f.projects, f.tasks, f.tasks.map(task => task.id)).map(row => row.task.id)),
    f.tasks.map(task => task.id));
});

test('MRU entries are bounded and revisiting a session moves its single reference to the front', () => {
  const f = fixture(); f.tasks = Array.from({ length: 14 }, (_, i) => ({ ...f.tasks[0], id: 'task-' + i }));
  let ids = [];
  for (const task of f.tasks) ids = nav.rememberRecentSession(ids, task.id, f.projects, f.tasks);
  assert.equal(ids.length, model.MAX_RECENT_SESSIONS); assert.equal(ids[0], 'task-13');
  assert.deepEqual(plain(ids), f.tasks.slice(-8).reverse().map(task => task.id));
  ids = nav.rememberRecentSession(ids, 'task-6', f.projects, f.tasks);
  assert.equal(ids[0], 'task-6'); assert.equal(new Set(ids).size, ids.length);
  assert.equal(nav.recentSessionRows(f.hosts, f.projects, f.tasks, [...ids, ...ids, ...f.tasks.map(t => t.id)]).length, model.MAX_RECENT_SESSIONS);
});

test('drafts, archived sessions, duplicates and deleted references never appear in recents', () => {
  const f = fixture(); const draft = model.newGlobalTask(); draft.draft = 'Unsent input'; f.tasks.push(draft);
  f.tasks[0].archived = true; f.tasks.filter(task => task.projectId === f.projects[1].id).forEach(task => { task.archived = true; });
  const ids = ['missing', ...f.tasks.map(task => task.id), f.tasks[2].id];
  const rows = nav.recentSessionRows(f.hosts, f.projects, f.tasks, ids);
  assert.deepEqual(plain(rows.map(row => row.task.id)), [f.tasks[2].id]);
  for (const id of ['missing', f.tasks[0].id, f.tasks[1].id, draft.id]) {
    assert.equal(nav.rememberRecentSession(ids, id, f.projects, f.tasks), ids);
  }
  const clean = nav.rememberRecentSession(ids, f.tasks[2].id, f.projects, f.tasks);
  assert.deepEqual(plain(clean), [f.tasks[2].id]);
  f.tasks[2].archived = true;
  const empty = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, { ...expanded, recentTaskIds: clean });
  assert.equal(empty.find(row => row.kind === 'recent').count, 0); assert.ok(empty.some(row => row.kind === 'recent-empty'));
});

test('removed connection history stays readable, while a rename or streamed response does not reorder shortcuts', () => {
  const f = fixture(), ids = f.tasks.map(task => task.id); f.hosts[0].removed = true;
  f.projects[0].name = 'Renamed project'; f.tasks[0].title = 'Renamed answer';
  f.tasks[1].messages.push({ id: 'a', role: 'assistant', text: 'Background response', time: '11:00' });
  const rows = nav.recentSessionRows(f.hosts, f.projects, f.tasks, ids);
  assert.deepEqual(plain(rows.map(row => row.task.id)), ids); assert.equal(rows[0].group.host.removed, true);
  assert.equal(rows[0].project.name, 'Renamed project'); assert.equal(rows[0].task.title, 'Renamed answer');
});

test('all four sections collapse independently with unique keys and shared original task references', () => {
  const f = fixture(); f.tasks.forEach(task => { task.pinned = true; });
  for (const recentCollapsed of [false, true]) for (const pinnedCollapsed of [false, true])
    for (const remoteCollapsed of [false, true]) for (const globalCollapsed of [false, true]) {
      const state = { ...expanded, recentTaskIds: f.tasks.map(task => task.id), recentCollapsed, pinnedCollapsed, remoteCollapsed, globalCollapsed };
      const rows = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, state);
      assert.equal(rows[0].kind, 'pinned'); assert.equal(rows[0].count, 3);
      assert.deepEqual(plain(rows.filter(row => ['pinned', 'recent', 'remote', 'global'].includes(row.kind)).map(row => row.kind)),
        ['pinned', 'recent', 'remote', 'global']);
      assert.equal(rows.filter(row => row.kind === 'recent-task').length, recentCollapsed ? 0 : 3);
      assert.equal(rows.filter(row => row.kind === 'pinned-task').length, pinnedCollapsed ? 0 : 3);
      assert.equal(rows.some(row => row.kind === 'host'), !remoteCollapsed);
      assert.equal(rows.some(row => row.kind === 'task' && row.task.scope === 'global'), !globalCollapsed);
      assert.equal(new Set(rows.map(row => row.id)).size, rows.length);
      assert.equal(rows.filter(row => row.kind === 'separator').length, 3);
      rows.filter(row => row.task).forEach(row => assert.ok(f.tasks.includes(row.task)));
    }
});

test('restoring/revealing the tree preserves independent recent order and collapse state without aliasing arrays', () => {
  const f = fixture();
  for (const recentCollapsed of [false, true]) {
    const value = { ...expanded, recentTaskIds: [f.tasks[1].id, f.tasks[0].id], recentCollapsed };
    const before = plain(value);
    for (const next of [nav.cleanProjectNavigation(value, f.hosts, f.projects), nav.revealProjectNavigation(value, f.projects[0]),
      nav.restoreProjectNavigation(value, f.hosts, f.projects, f.tasks[0])]) {
      assert.deepEqual(plain(next.recentTaskIds), value.recentTaskIds); assert.equal(next.recentCollapsed, recentCollapsed);
      next.recentTaskIds.push('later-mutation'); assert.deepEqual(plain(value), before);
    }
  }
});

test('old records without visit history show a neutral empty group instead of inventing recency', () => {
  const f = fixture(); const state = nav.restoreProjectNavigation(undefined, f.hosts, f.projects, f.tasks[0]);
  const rows = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, state);
  assert.equal(rows[0].kind, 'pinned'); assert.ok(rows.some(row => row.kind === 'recent-empty'));
  assert.ok(rows.some(row => row.kind === 'task')); assert.equal(state.recentTaskIds, undefined);
});
