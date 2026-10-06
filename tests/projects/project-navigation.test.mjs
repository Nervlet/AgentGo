import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const nav = loadEts('entry/src/main/ets/features/projects/model/ProjectNavigation.ets', { '../../../core/workspace/WorkbenchModels': model,
  '../../../core/workspace/SessionActivity': loadEts('entry/src/main/ets/core/workspace/SessionActivity.ets') });
const plain = value => JSON.parse(JSON.stringify(value));
const expanded = { collapsedHostIds: [], collapsedProjectIds: [] };

test('pinned entry gathers project and global sessions while excluding drafts and all archives', () => {
  const f = fixture(); const global = model.newGlobalTask();
  global.messages = [{ id: 'g', role: 'user', text: 'work', time: 'now' }]; global.pinned = true;
  f.tasks[0].pinned = true; f.tasks[1].pinned = true; f.tasks.filter(task => task.projectId === f.projects[1].id).forEach(task => { task.archived = true; });
  const draft = { ...model.newGlobalTask(), pinned: true };
  const archived = { ...global, id: 'archived-global', archived: true };
  const tasks = [f.tasks[0], global, f.tasks[1], draft, archived]; const before = plain(tasks);
  const rows = nav.pinnedSessionRows(f.hosts, f.projects, tasks);
  assert.deepEqual(plain(rows.map(row => row.task.id)), [f.tasks[0].id, global.id]);
  assert.equal(rows[0].group.host.id, f.hosts[0].id); assert.equal(rows[0].project.id, f.projects[0].id);
  assert.equal(rows[1].group, undefined); assert.deepEqual(plain(tasks), before);
  f.hosts[0].removed = true;
  assert.equal(nav.pinnedSessionRows(f.hosts, f.projects, tasks)[0].task.id, f.tasks[0].id, 'removed host history stays readable');
});

function fixture() {
  const host = { id: 'a', name: 'Same name', hostname: 'a.local', username: 'dev', port: 22, authentication: 'privateKey' };
  const hosts = [host, { ...host, id: 'b' }, { ...host, id: 'empty' }, { ...host, id: 'removed', removed: true }];
  const first = model.bindProjectLocation(model.newProject('Frontend'), host, '~/frontend');
  const second = model.bindProjectLocation(model.newProject('Backend'), hosts[1], '~/backend');
  const pending = model.newProject('Unconfigured');
  const retired = { ...model.newProject('Old project'), locations: [{ id: 'old-location', hostId: 'removed', directory: '~/old', label: 'old', retired: true }], defaultLocationId: '' };
  const projects = [first, second, pending, retired];
  const tasks = [model.newProjectTask(first, first.locations[0], host, 'First'), model.newProjectTask(second, second.locations[0], hosts[1], 'Second')];
  tasks.forEach(task => { task.messages = [{ id: 'user-' + task.id, role: 'user', text: task.title, time: '10:00' }]; });
  return { hosts, projects, tasks };
}

test('machine groups use real connection IDs, retain empty machines and removed history, and omit unconfigured project drafts', () => {
  const f = fixture(); const before = plain(f);
  const groups = nav.projectHostGroups(f.hosts, f.projects, f.tasks, false);
  assert.deepEqual(plain(groups.map(group => group.id)), ['a', 'b', 'empty', 'removed']);
  assert.equal(groups[0].projects[0].id, f.projects[0].id); assert.equal(groups[1].projects[0].id, f.projects[1].id);
  assert.equal(groups[2].projects.length, 0); assert.equal(groups[3].projects[0].id, f.projects[3].id);
  assert.ok(!groups.some(group => group.projects.some(project => project.id === f.projects[2].id)));
  assert.deepEqual(plain(f), before);
});

test('machine collapse hides its projects and sessions while project collapse hides only its sessions', () => {
  const f = fixture(); const groups = nav.projectHostGroups(f.hosts, f.projects, f.tasks, false);
  const before = plain(f);
  const rows = nav.projectNavigationRows(groups, f.tasks, { collapsedHostIds: ['a'], collapsedProjectIds: [f.projects[1].id] }, false, false);
  assert.equal(rows.filter(row => row.kind === 'host').length, 4);
  assert.ok(!rows.some(row => row.id === 'project-' + f.projects[0].id));
  assert.ok(!rows.some(row => row.task?.id === f.tasks[0].id));
  assert.ok(rows.some(row => row.id === 'project-' + f.projects[1].id));
  assert.ok(!rows.some(row => row.task?.id === f.tasks[1].id));
  assert.deepEqual(plain(f), before);
  const reopened = nav.projectNavigationRows(groups, f.tasks, expanded, false, false);
  assert.deepEqual(plain(reopened.filter(row => row.kind === 'task').map(row => row.task.id)), f.tasks.map(task => task.id));
  assert.equal(new Set(reopened.map(row => row.id)).size, reopened.length);
});

test('archive filtering selects explicitly archived sessions regardless of project grouping', () => {
  const f = fixture(); f.tasks[0].archived = true; f.tasks.filter(task => task.projectId === f.projects[1].id).forEach(task => { task.archived = true; });
  const active = nav.projectNavigationRows(nav.projectHostGroups(f.hosts, f.projects, f.tasks, false), f.tasks, expanded, false, false);
  assert.ok(!active.some(row => row.kind === 'task'));
  const archivedGroups = nav.projectHostGroups(f.hosts, f.projects, f.tasks, true);
  assert.deepEqual(plain(archivedGroups.map(group => group.id)), ['a', 'b']);
  const archived = nav.projectNavigationRows(archivedGroups, f.tasks, expanded, true, false);
  assert.deepEqual(plain(archived.filter(row => row.kind === 'task').map(row => row.task.id)), f.tasks.map(task => task.id));
});

test('restore reveals the selected session ancestors while remembering all unrelated collapse choices', () => {
  const f = fixture(); const saved = { collapsedHostIds: ['a', 'b', 'empty', 'stale', 'unconfigured-projects'], collapsedProjectIds: [f.projects[0].id, f.projects[1].id, 'stale'] };
  const before = plain(saved); const restored = nav.restoreProjectNavigation(saved, f.hosts, f.projects, f.tasks[1]);
  assert.deepEqual(plain(restored.collapsedHostIds), ['a', 'empty']); assert.deepEqual(plain(restored.collapsedProjectIds), [f.projects[0].id]);
  assert.deepEqual(plain(saved), before);
  const defaults = nav.restoreProjectNavigation(undefined, f.hosts, f.projects, f.tasks[1]);
  assert.ok(defaults.collapsedHostIds.includes('a')); assert.ok(!defaults.collapsedHostIds.includes('b'));
  const rows = nav.projectNavigationRows(nav.projectHostGroups(f.hosts, f.projects, f.tasks, false), f.tasks, defaults, false, false);
  assert.ok(rows.some(row => row.task?.id === f.tasks[1].id));
});

test('manage mode can expose project sessions without rewriting saved expansion choices', () => {
  const f = fixture(); const saved = { collapsedHostIds: ['b'], collapsedProjectIds: [f.projects[0].id] }; const before = plain(saved);
  const rows = nav.projectNavigationRows(nav.projectHostGroups(f.hosts, f.projects, f.tasks, false), f.tasks, saved, false, true);
  assert.ok(rows.some(row => row.task?.id === f.tasks[0].id)); assert.ok(!rows.some(row => row.task?.id === f.tasks[1].id));
  assert.deepEqual(plain(saved), before); assert.deepEqual(plain(nav.toggleNavigationId(['a'], 'a')), []);
  assert.deepEqual(plain(nav.toggleNavigationId([], 'a')), ['a']);
});


test('blank and typed drafts stay out of the sidebar while explicit management keeps them recoverable', () => {
  const f = fixture(); const project = f.projects[0];
  const draft = model.newProjectTask(project, project.locations[0], f.hosts[0], '新会话');
  const groups = nav.projectHostGroups(f.hosts, f.projects, [draft], false);
  for (const text of ['', '   ', '还没有发送的问题']) {
    draft.draft = text;
    const before = plain(draft);
    const rows = nav.projectNavigationRows(groups, [draft], expanded, false, false);
    assert.ok(!rows.some(row => row.kind === 'task'));
    assert.ok(!rows.some(row => row.id === 'project-' + project.id));
    assert.ok(!rows.some(row => row.kind === 'empty'));
    assert.deepEqual(plain(draft), before);
    const management = nav.projectNavigationRows(groups, [draft], expanded, false, true);
    assert.ok(management.some(row => row.task?.id === draft.id));
  }
});

test('global sessions follow every project in normal, manage and archive lists', () => {
  for (const mode of ['projects', 'manage', 'archives']) {
    const f = fixture();
    const global = model.newGlobalTask();
    global.messages = [{ id: 'global-user', role: 'user', text: '调整外观', time: '10:00' }];
    const archive = mode === 'archives';
    if (archive) [...f.tasks, global].forEach(task => { task.archived = true; });
    const tasks = [global, ...f.tasks];
    const groups = nav.projectHostGroups(f.hosts, f.projects, tasks, archive);
    for (const navigation of [expanded, { collapsedHostIds: f.hosts.map(host => host.id), collapsedProjectIds: [] }]) {
      const before = plain({ tasks, navigation });
      const rows = nav.projectNavigationRows(groups, tasks, navigation, archive, mode === 'manage');
      assert.deepEqual(plain(rows.slice(-2).map(row => row.id)), ['global-sessions', 'task-' + global.id]);
      assert.ok(rows.slice(0, -2).every(row => row.kind !== 'global' && row.task?.scope !== 'global'));
      assert.deepEqual(plain({ tasks, navigation }), before);
    }
  }
});

test('global creation remains available without machines while drafts and archives stay filtered', () => {
  const draft = model.newGlobalTask();
  const archived = { ...model.newGlobalTask(), archived: true };
  const tasks = [draft, archived];
  assert.deepEqual(plain(nav.projectNavigationRows([], tasks, expanded, false, false).map(row => row.id)), ['global-sessions']);
  assert.deepEqual(plain(nav.projectNavigationRows([], tasks, expanded, true, false).map(row => row.id)), ['global-sessions', 'task-' + archived.id]);
  assert.deepEqual(plain(nav.projectNavigationRows([], [draft], expanded, true, false)), []);
  draft.messages = [{ id: 'first-user', role: 'user', text: '你好', time: '10:00' }];
  const rows = nav.projectNavigationRows([], tasks, expanded, false, false);
  assert.deepEqual(plain(rows.map(row => row.id)), ['global-sessions', 'task-' + draft.id]);
});

test('archiving the last project session removes its empty group from the main list', () => {
  const f = fixture();
  f.tasks.forEach(task => { task.archived = true; });
  const groups = nav.projectHostGroups(f.hosts, f.projects, f.tasks, false);
  const rows = nav.projectNavigationRows(groups, f.tasks, expanded, false, false);
  assert.ok(!rows.some(row => row.id === 'project-' + f.projects[0].id));
  assert.ok(rows.some(row => row.id === 'host-empty'));
  assert.ok(!rows.some(row => row.kind === 'task' || row.kind === 'empty'));
  const managed = nav.projectNavigationRows(groups, f.tasks, expanded, false, true);
  assert.ok(managed.some(row => row.id === 'empty-project-' + f.projects[0].id));
  assert.ok(managed.some(row => row.id === 'empty-host-empty'));
});

test('same-named projects stay separate across machines and retain the correct machine metadata', () => {
  const f = fixture(); f.projects[1].name = f.projects[0].name;
  const rows = nav.projectNavigationRows(nav.projectHostGroups(f.hosts, f.projects, f.tasks, false), f.tasks, expanded, false, false);
  const projects = rows.filter(row => row.kind === 'project');
  assert.equal(projects[0].project.name, projects[1].project.name);
  assert.notEqual(projects[0].id, projects[1].id);
  assert.equal(projects[0].group.host.id, f.tasks[0].hostId);
  assert.equal(projects[1].group.host.id, f.tasks[1].hostId);
  assert.equal(rows.filter(row => row.kind === 'host').length, f.hosts.length);
});

test('the first user turn publishes one stable sidebar row, including after persistence and repeated snapshots', () => {
  const f = fixture(); const project = f.projects[0];
  const draft = model.newProjectTask(project, project.locations[0], f.hosts[0], '新会话');
  draft.draft = '修复连接';
  const projection = loadEts('entry/src/main/ets/core/workspace/AgentConversationProjection.ets', { './TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets'),
    '../../shared/model/ClockTime': loadEts('entry/src/main/ets/shared/model/ClockTime.ets') });
  const remote = { status: 'idle', messages: [] };
  let current = projection.projectAgentConversation(draft, remote);
  const groups = nav.projectHostGroups(f.hosts, f.projects, [current], false);
  assert.ok(!nav.projectNavigationRows(groups, [current], expanded, false, false).some(row => row.kind === 'task'));
  remote.status = 'running';
  remote.messages = [{ id: 'u1', role: 'user', text: '修复连接', createdAt: '2026-09-14T10:00:00Z' }];
  current = projection.projectAgentConversation(current, remote, '修复连接');
  for (let i = 0; i < 3; i++) {
    current = projection.projectAgentConversation(plain(current), remote);
    const rows = nav.projectNavigationRows(groups, [current], expanded, false, false).filter(row => row.kind === 'task');
    assert.equal(rows.length, 1); assert.equal(rows[0].task.id, draft.id);
    assert.equal(rows[0].task.title, '修复连接'); assert.equal(rows[0].task.draft, '');
  }
});

test('new conversation reuses the project draft and preserves typed input, target and selected draft', () => {
  const f = fixture(); const project = f.projects[0]; const location = project.locations[0];
  const blank = model.newProjectTask(project, location, f.hosts[0], '新会话');
  const typed = model.newProjectTask(project, location, f.hosts[0], '新会话'); typed.draft = '未发送的问题';
  const tasks = [blank, typed, ...f.tasks]; const before = plain(tasks);
  assert.strictEqual(model.reusableProjectDraft(tasks, project, location), typed);
  assert.strictEqual(model.reusableProjectDraft(tasks, project, location, blank.id), blank);
  assert.strictEqual(model.reusableProjectDraft(tasks, project, location, typed.id), typed);
  assert.equal(model.reusableProjectDraft(f.tasks, project, location), undefined);
  assert.deepEqual(plain(tasks), before);
  const restored = plain(tasks);
  assert.equal(model.reusableProjectDraft(restored, project, location).draft, typed.draft);
  assert.equal(model.reusableProjectDraft(restored, project, location).id, typed.id);
});

test('draft reuse never takes archived, active, historical or differently bound sessions', () => {
  const f = fixture(); const project = f.projects[0]; const location = project.locations[0];
  const blank = model.newProjectTask(project, location, f.hosts[0], '新会话');
  const variations = [{ archived: true }, { status: 'running' }, { status: 'waiting' },
    { status: 'completed' }, { hostId: 'b' }, { directory: '~/another' },
    { projectId: f.projects[1].id }, { locationId: 'other' },
    { messages: [{ id: 'u', role: 'user', text: 'question', time: '10:00' }] },
    { messages: [{ id: 'a', role: 'assistant', text: 'recovered history', time: '10:00' }] }];
  for (const change of variations) {
    assert.equal(model.reusableProjectDraft([{ ...blank, ...change }], project, location), undefined);
  }
});

test('inline pinned disclosure hides only shortcuts while keeping the complete tree and unique row keys', () => {
  const f = fixture(); f.tasks[0].pinned = true;
  const global = model.newGlobalTask(); global.pinned = true;
  global.messages = [{ id: 'g', role: 'user', text: 'work', time: 'now' }]; f.tasks.push(global);
  const navigation = { collapsedHostIds: ['b'], collapsedProjectIds: [f.projects[3].id], pinnedCollapsed: false };
  const before = plain({ ...f, navigation });
  const tree = nav.projectNavigationRows(nav.projectHostGroups(f.hosts, f.projects, f.tasks, false), f.tasks, navigation, false, false);
  const open = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, navigation);
  const closed = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, { ...navigation, pinnedCollapsed: true });
  assert.deepEqual(plain(open.find(row => row.kind === 'pinned')), { id: 'pinned-sessions', kind: 'pinned', count: 2 });
  assert.deepEqual(plain(open.filter(row => row.kind === 'pinned-task').map(row => row.task.id)), [f.tasks[0].id, global.id]);
  const content = rows => rows.filter(row => !['recent', 'recent-empty', 'recent-task', 'pinned', 'pinned-task', 'remote', 'separator'].includes(row.kind));
  assert.deepEqual(plain(content(open)), plain(tree)); assert.deepEqual(plain(content(closed)), plain(tree));
  for (const rows of [open, closed]) {
    assert.equal(new Set(rows.map(row => row.id)).size, rows.length);
    assert.deepEqual(plain(rows.slice(-2).map(row => row.id)), ['global-sessions', 'task-' + global.id]);
  }
  assert.deepEqual(plain({ ...f, navigation }), before);
});

test('unpinning or archiving the last shortcut leaves an expandable empty group and the machine tree', () => {
  const f = fixture(); const task = f.tasks[0]; task.pinned = true;
  for (const change of [{ pinned: false }, { archived: true }]) {
    const tasks = f.tasks.map(t => t.id === task.id ? { ...t, ...change } : t);
    const rows = nav.sidebarNavigationRows(f.hosts, f.projects, tasks, expanded);
    assert.equal(rows.find(row => row.kind === 'pinned').count, 0); assert.ok(rows.some(row => row.kind === 'pinned-empty'));
    assert.ok(rows.some(row => row.kind === 'host')); assert.ok(rows.some(row => row.kind === 'project'));
    assert.ok(!rows.some(row => row.kind === 'pinned-task'));
    const closed = nav.sidebarNavigationRows(f.hosts, f.projects, tasks, { ...expanded, pinnedCollapsed: true });
    assert.ok(!closed.some(row => row.kind === 'pinned-empty')); assert.ok(closed.some(row => row.kind === 'pinned'));
  }
});

test('restoring and revealing projects never reset a saved pinned disclosure choice', () => {
  const f = fixture();
  for (const pinnedCollapsed of [false, true]) {
    const saved = { collapsedHostIds: ['a', 'stale'], collapsedProjectIds: [f.projects[0].id], pinnedCollapsed };
    assert.equal(nav.cleanProjectNavigation(saved, f.hosts, f.projects).pinnedCollapsed, pinnedCollapsed);
    assert.equal(nav.revealProjectNavigation(saved, f.projects[0]).pinnedCollapsed, pinnedCollapsed);
    assert.equal(nav.restoreProjectNavigation(saved, f.hosts, f.projects, f.tasks[0]).pinnedCollapsed, pinnedCollapsed);
  }
  const defaults = nav.restoreProjectNavigation(expanded, f.hosts, f.projects, f.tasks[0]);
  f.tasks[0].pinned = true;
  assert.ok(nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, defaults).some(row => row.kind === 'pinned-task'));
});

test('existing sidebar sections collapse independently beside recent sessions with stable boundaries', () => {
  const f = fixture(); f.tasks[0].pinned = true;
  const global = model.newGlobalTask(); global.pinned = true;
  global.messages = [{ id: 'g', role: 'user', text: 'work', time: 'now' }]; f.tasks.push(global);
  for (const remoteCollapsed of [false, true]) for (const globalCollapsed of [false, true]) {
    const navigation = { ...expanded, pinnedCollapsed: false, remoteCollapsed, globalCollapsed };
    const rows = nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, navigation);
    assert.equal(rows.some(r => r.kind === 'host'), !remoteCollapsed);
    assert.equal(rows.some(r => r.kind === 'task' && r.task.scope === 'global'), !globalCollapsed);
    assert.equal(rows.filter(r => r.kind === 'pinned-task').length, 2);
    assert.deepEqual(plain(rows.filter(r => ['pinned','remote','global','separator'].includes(r.kind)).map(r=>r.id)),
      ['pinned-sessions','separator-recent','separator-remote','remote-machines','separator-global','global-sessions']);
    assert.equal(new Set(rows.map(r=>r.id)).size,rows.length);
    const restored = nav.restoreProjectNavigation(navigation,f.hosts,f.projects,f.tasks[0]);
    assert.equal(restored.remoteCollapsed,remoteCollapsed); assert.equal(restored.globalCollapsed,globalCollapsed);
    assert.equal(nav.revealProjectNavigation(navigation,f.projects[0]).remoteCollapsed,false);
  }
});
