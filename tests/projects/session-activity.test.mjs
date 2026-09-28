import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { loadEts } from '../helpers/ets-loader.mjs';
const activity = loadEts('entry/src/main/ets/core/workspace/SessionActivity.ets');
const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const nav = loadEts('entry/src/main/ets/features/projects/model/ProjectNavigation.ets', {
  '../../../core/workspace/WorkbenchModels': model, '../../../core/workspace/SessionActivity': activity
});
const plain = value => JSON.parse(JSON.stringify(value));
const task = { id: 'task', status: 'completed' };
const view = overrides => ({ taskId: task.id, connected: true, busy: false, error: '', sshState: { phase: 'ready' },
  snapshot: { status: 'idle', activeRunId: null }, ...overrides });

test('only a synchronized active run is running; connectivity and a stored running flag are not proof', () => {
  assert.equal(activity.sessionActivity(task, view()), 'idle');
  const running = { ...task, status: 'running' }, active = { status: 'running', activeRunId: 'run' };
  assert.equal(activity.sessionActivity(running), 'syncing');
  assert.equal(activity.sessionActivity(running, view({ taskId: 'another' })), 'syncing');
  assert.equal(activity.sessionActivity(running, view({ snapshot: active })), 'running');
  assert.equal(activity.sessionActivity(running, view({ connected: false, snapshot: active })), 'syncing');
  assert.equal(activity.sessionActivity(running, view({ synchronizing: true, snapshot: active })), 'syncing');
  assert.equal(activity.sessionActivity(running, view()), 'idle', 'fresh idle snapshot settles a previously running task');
  assert.equal(activity.sessionActivity(task, view({ busy: true })), 'preparing');
  assert.equal(activity.sessionActivity(task, view({ connected: false, busy: true })), 'preparing');
  assert.equal(activity.sessionActivity(task, view({ connected: false, error: 'Lost old idle connection' })), 'idle');
  assert.equal(activity.sessionActivity(task, view({ snapshot: { status: 'failed', activeRunId: null } })), 'failed');
});

test('human interaction is distinct from automatic credential processing and uncertain operations', () => {
  for (const phase of ['idle', 'verify', 'auth', 'ready']) for (const busy of [false, true]) {
    assert.equal(activity.sessionActivity(task, view({ sshState: { phase, credentialBusy: busy, requiresInteraction: true } })), 'attention');
    assert.equal(activity.sessionActivity(task, view({ sshState: { phase, credentialBusy: busy, requiresInteraction: false } })), 'idle');
    assert.equal(activity.sessionActivity(task, view({ sshState: { phase, credentialBusy: busy } })),
      ['verify', 'auth'].includes(phase) && !busy ? 'attention' : 'idle');
  }
  assert.equal(activity.sessionActivity(task, view({ pendingOperation: true, connected: false })), 'syncing');
  assert.equal(activity.sessionActivity(task, view({ pendingOperation: true })), 'attention');
  assert.equal(activity.sessionActivity(task, view({ pendingOperation: true, busy: true })), 'preparing');
  assert.equal(activity.sessionActivity({ ...task, status: 'waiting' }), 'syncing');
});

test('local paused/resuming/blocked work remains discoverable without pretending it is executing', () => {
  const local = { ...task, scope: 'global' };
  assert.equal(activity.sessionActivity(local, view({ paused: true })), 'paused');
  assert.equal(activity.sessionActivity(local, view({ paused: true, busy: true })), 'preparing');
  assert.equal(activity.sessionActivity(local, view({ paused: true, error: 'Recover account first' })), 'attention');
  assert.equal(activity.sessionActivity(local, view({ connected: false, snapshot: { status: 'running', activeRunId: 'r' } })), 'syncing');
  assert.equal(activity.sessionActivity(local, view({ snapshot: { status: 'running', activeRunId: 'r' } })), 'running');
});

test('transient updates preserve array identity across tokens and never retain messages or credentials', () => {
  const first = activity.updateSessionActivity([], task, view());
  assert.equal(activity.updateSessionActivity(first, task, view({ status: 'New translated label', tools: ['tool'], snapshot: { status: 'idle', messages: ['different'] } })), first);
  const next = activity.updateSessionActivity(first, task, view({ busy: true }));
  assert.notEqual(next, first); assert.deepEqual(plain(next), [{ taskId: task.id, state: 'preparing' }]);
  assert.equal(activity.activityInProgress('failed'), false); assert.equal(activity.activityInProgress('idle'), false);
  for (const state of ['running', 'syncing', 'attention', 'preparing', 'paused']) assert.equal(activity.activityInProgress(state), true);
  assert.equal(activity.activityLabel('idle', true), '新回复'); assert.match(activity.activityDescription('syncing', true), /状态待同步.*新回复未读/);
});

function fixture() {
  const hosts = ['a', 'b'].map(id => ({ id, name: id, hostname: id, port: 22, username: 'dev', authentication: 'password' }));
  const projects = hosts.map(host => model.bindProjectLocation(model.newProject('Same name'), host, '/repo'));
  const tasks = Array.from({ length: 12 }, (_, index) => {
    const project = projects[index % 2];
    const task = model.newProjectTask(project, project.locations[0], hosts[index % 2], 'Long session ' + index);
    task.messages = [{ id: 'u' + index, role: 'user', text: 'Work', time: '' }]; task.status = 'running'; return task;
  });
  const global = model.newGlobalTask(); global.status = 'running'; tasks.push(global);
  return { hosts, projects, tasks, global };
}

test('in-progress shortcuts aggregate all machines and global tasks without the recent-session cap or ownership changes', () => {
  const f = fixture(), before = plain(f), entries = f.tasks.map(task => ({ taskId: task.id, state: 'running' }));
  const rows = nav.activeSessionRows(f.hosts, f.projects, f.tasks, entries);
  assert.equal(rows.length, 13); rows.forEach((row, i) => { assert.equal(row.task, f.tasks[i]); assert.equal(row.id, 'active-task-' + f.tasks[i].id); });
  assert.equal(rows[0].group.host, f.hosts[0]); assert.equal(rows[1].project, f.projects[1]); assert.equal(rows.at(-1).group, undefined);
  assert.deepEqual(plain(f), before);
});

test('token updates, unread completion, reconnects and MRU visits do not reorder remaining active sessions', () => {
  const f = fixture(), entries = f.tasks.map(task => ({ taskId: task.id, state: 'running' }));
  const state = { collapsedHostIds: f.hosts.map(host => host.id), collapsedProjectIds: f.projects.map(p => p.id),
    recentTaskIds: f.tasks.slice(0, 8).map(task => task.id).reverse() };
  let rows = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, state, entries);
  assert.equal(rows[0].kind, 'active'); assert.equal(rows[0].count, 13);
  const keys = rows.filter(row => row.kind === 'active-task').map(row => row.id);
  f.tasks[0].messages.push({ id: 'a', role: 'assistant', text: 'Streaming', time: '' });
  state.recentTaskIds.reverse(); entries[4].state = 'syncing'; entries[2].state = 'attention';
  rows = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, state, entries);
  assert.deepEqual(rows.filter(row => row.kind === 'active-task').map(row => row.id), keys);
  entries[5].state = 'idle'; f.tasks[5].status = 'completed'; f.tasks[5].unreadReplyId = 'a';
  rows = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, state, entries);
  assert.deepEqual(rows.filter(row => row.kind === 'active-task').map(row => row.id), keys.filter((_key, i) => i !== 5));
  assert.equal(new Set(rows.map(row => row.id)).size, rows.length);
  assert.equal(f.tasks[5].unreadReplyId, 'a');
});

test('active disclosure persists independently, hides the empty section, and excludes archived or unsent sessions', () => {
  const f = fixture(); const state = { collapsedHostIds: [], collapsedProjectIds: [], activeCollapsed: true, recentCollapsed: false };
  f.tasks[0].archived = true; f.projects[1].archived = true;
  const draft = model.newGlobalTask(); f.tasks.push(draft);
  f.hosts[0].removed = true;
  const entries = [{ taskId: draft.id, state: 'preparing' }];
  const active = nav.activeSessionRows(f.hosts, f.projects, f.tasks, entries);
  assert.equal(active.length, 6); assert.equal(active[0].group.host.removed, true);
  for (const copy of [nav.cleanProjectNavigation(state, f.hosts, f.projects), nav.revealProjectNavigation(state, f.projects[0]),
    nav.restoreProjectNavigation(state, f.hosts, f.projects, f.tasks[2])]) assert.equal(copy.activeCollapsed, true);
  const rows = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, state, entries);
  assert.equal(rows[0].kind, 'active'); assert.equal(rows[0].count, 6); assert.equal(rows.some(row => row.kind === 'active-task'), false);
  f.tasks.forEach(task => { task.status = 'completed'; });
  assert.equal(nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, state)[0].kind, 'recent');
});

test('collapsed parents expose unread work outside recents without repeating counts on expanded groups or including archives', () => {
  const f = fixture(); f.tasks.forEach(task => { task.status = 'completed'; task.unreadReplyId = 'answer-' + task.id;
    task.messages.push({ id: task.unreadReplyId, role: 'assistant', text: 'Finished', time: '' }); });
  f.tasks[0].archived = true; f.projects[1].archived = true;
  const state = { remoteCollapsed: true, globalCollapsed: true, collapsedHostIds: f.hosts.map(host => host.id),
    collapsedProjectIds: f.projects.map(project => project.id), recentTaskIds: [] };
  const count = (rows, kind) => rows.find(row => row.kind === kind)?.unreadCount;
  let rows = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, state);
  assert.equal(count(rows, 'remote'), 5); assert.equal(count(rows, 'global'), 1); assert.equal(count(rows, 'host'), undefined);
  state.remoteCollapsed = false; rows = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, state);
  assert.equal(count(rows, 'remote'), undefined); assert.equal(count(rows, 'host'), 5);
  state.collapsedHostIds = []; rows = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, state);
  assert.equal(count(rows, 'host'), undefined); assert.equal(count(rows, 'project'), 5);
  f.tasks[2].unreadReplyId = undefined; rows = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, state);
  assert.equal(count(rows, 'project'), 4);
  state.collapsedProjectIds = []; state.globalCollapsed = false; rows = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, state);
  assert.equal(rows.some(row => row.unreadCount), false); assert.equal(rows.some(row => row.kind === 'active'), false);
});

test('shared status badge uses semantic colors, scalable text and native progress without shrinking touch targets', () => {
  const component = readFileSync(new URL('../../entry/src/main/ets/features/projects/components/ProjectNavigation.ets', import.meta.url), 'utf8');
  const badge = readFileSync(new URL('../../entry/src/main/ets/features/projects/components/SessionActivityBadge.ets', import.meta.url), 'utf8');
  assert.match(component, /row\.kind === 'active-task'/); assert.match(component, /this\.sectionRow\('active', '进行中/);
  assert.match(component, /SessionActivityBadge\(/); assert.match(component, /this\.statusDescription\(task\)/);
  assert.match(component, /minHeight: shortcut \? ComponentMetrics\.touchSize/);
  assert.match(badge, /LoadingProgress\(\)/); assert.match(badge, /enableLoading\(this\.foreground\)/);
  assert.match(badge, /fontSize\(ComponentMetrics\.typeCaption\)/); assert.match(badge, /maxLines\(2\)/);
  assert.match(badge, /app.color.warning_color/); assert.match(badge, /app.color.error_color/);
  assert.doesNotMatch(badge, /#[0-9a-f]{3,8}|setInterval|\.opacity\(/i);
});
