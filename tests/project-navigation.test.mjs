import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from './helpers/ets-loader.mjs';
const model = loadEts('entry/src/main/ets/model/WorkbenchModels.ets');
const nav = loadEts('entry/src/main/ets/model/ProjectNavigation.ets');
const plain = value => JSON.parse(JSON.stringify(value));
const expanded = { collapsedHostIds: [], collapsedProjectIds: [] };

function fixture() {
  const host = { id: 'a', name: 'Same name', hostname: 'a.local', username: 'dev', port: 22, authentication: 'privateKey', isDemo: false };
  const hosts = [host, { ...host, id: 'b' }, { ...host, id: 'empty' }, { ...host, id: 'removed', removed: true }, { ...host, id: 'demo', isDemo: true }];
  const first = model.bindProjectLocation(model.newProject('Frontend', false), host, '~/frontend');
  const second = model.bindProjectLocation(model.newProject('Backend', false), hosts[1], '~/backend');
  const pending = model.newProject('Unconfigured', false);
  const retired = { ...model.newProject('Old project', false), locations: [{ id: 'old-location', hostId: 'removed', directory: '~/old', label: 'old', retired: true }], defaultLocationId: '' };
  const projects = [first, second, pending, retired];
  const tasks = [model.newProjectTask(first, first.locations[0], host, 'First'), model.newProjectTask(second, second.locations[0], hosts[1], 'Second')];
  return { hosts, projects, tasks };
}

test('machine groups use real connection IDs, retain empty machines and removed history, and omit legacy drafts', () => {
  const f = fixture(); const before = plain(f);
  const groups = nav.projectHostGroups(f.hosts, f.projects, f.tasks, false);
  assert.deepEqual(plain(groups.map(group => group.id)), ['a', 'b', 'empty', 'removed']);
  assert.equal(groups[0].projects[0].id, f.projects[0].id); assert.equal(groups[1].projects[0].id, f.projects[1].id);
  assert.equal(groups[2].projects.length, 0); assert.equal(groups[3].projects[0].id, f.projects[3].id);
  assert.ok(!groups.some(group => group.projects.some(project => project.id === f.projects[2].id)));
  assert.deepEqual(plain(f), before);
});

test('collapsing a machine hides its descendants while collapsing a project hides only its sessions', () => {
  const f = fixture(); const groups = nav.projectHostGroups(f.hosts, f.projects, f.tasks, false);
  const before = plain(f);
  const rows = nav.projectNavigationRows(groups, f.tasks, { collapsedHostIds: ['a'], collapsedProjectIds: [f.projects[1].id] }, false, false);
  assert.ok(rows.some(row => row.id === 'host-a')); assert.ok(!rows.some(row => row.project?.id === f.projects[0].id));
  assert.ok(rows.some(row => row.id === 'project-' + f.projects[1].id)); assert.ok(!rows.some(row => row.kind === 'task'));
  assert.deepEqual(plain(f), before);
  const reopened = nav.projectNavigationRows(groups, f.tasks, expanded, false, false);
  assert.deepEqual(plain(reopened.filter(row => row.kind === 'task').map(row => row.task.id)), f.tasks.map(task => task.id));
  assert.equal(new Set(reopened.map(row => row.id)).size, reopened.length);
});

test('archive filtering includes archived sessions under active projects and all sessions of archived projects', () => {
  const f = fixture(); f.tasks[0].archived = true; f.projects[1].archived = true;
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
