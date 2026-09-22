import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const management = loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': model });
const removal = loadEts('entry/src/main/ets/core/ssh/HostRemoval.ets');
const hosts = loadEts('entry/src/main/ets/core/ssh/HostProfile.ets');
const plain = value => JSON.parse(JSON.stringify(value));

function fixture() {
  const host = { id: 'dev', name: 'Dev', hostname: 'dev.local', username: 'dev',
    port: 22, authentication: 'privateKey', credentialId: 'key' };
  const other = { ...host, id: 'other', hostname: 'other.local' };
  const project = model.bindProjectLocation(model.newProject('Project'), host, '~/app', 'App');
  const otherProject = model.bindProjectLocation(model.newProject('Other'), other, '~/other', 'Other');
  const task = model.newProjectTask(project, project.locations[0], host, 'Work');
  task.draft = 'draft'; task.messages = [{ id: 'm', role: 'user', text: 'history', time: 'now' }];
  const second = model.newProjectTask(otherProject, otherProject.locations[0], other, 'Other');
  const state = model.emptyWorkbench();
  state.hosts = [host, other]; state.projects = [project, otherProject]; state.tasks = [task, second];
  state.workspaces = [model.newWorkspace(host.id, '~/app'), model.newWorkspace(other.id, '~/other')];
  state.workspaces[0].tabs[0].output = 'terminal history';
  state.workspaces[0].toolsVisible = false;
  state.selectedTaskId = task.id;
  return state;
}

test('renaming a project updates all historical task labels without changing execution identity', () => {
  const state = fixture(); state.tasks[0].archived = true;
  const before = plain(state);
  const renamed = management.renameProject(state, state.projects[0].id, '  Renamed  ');
  assert.equal(renamed.projects[0].name, 'Renamed');
  assert.equal(renamed.tasks[0].project, 'Renamed');
  assert.equal(renamed.tasks[1].project, before.tasks[1].project);
  assert.equal(renamed.tasks[0].archived, true);
  for (const key of ['id', 'hostId', 'locationId', 'directory', 'draft']) assert.equal(renamed.tasks[0][key], before.tasks[0][key]);
  assert.deepEqual(plain(renamed.workspaces), before.workspaces);
  assert.deepEqual(plain(state), before);
  const title = management.renameTask(renamed, renamed.tasks[0].id, 'New title');
  assert.equal(title.tasks[0].title, 'New title');
  assert.equal(title.selectedTaskId, renamed.selectedTaskId);
  assert.equal(management.renameTask(title, 'missing', 'Name'), title);
  for (const value of ['', '  ', 'bad\nname', 'bad\0name', 'x'.repeat(81)]) {
    assert.throws(() => management.renameTask(state, state.tasks[0].id, value));
    assert.throws(() => management.renameProject(state, state.projects[0].id, value));
  }
});

test('archive and restore only change organization, retaining histories and individual task archive state', () => {
  const state = fixture();
  const taskArchived = management.setTaskArchived(state, state.tasks[0].id, true);
  assert.equal(taskArchived.selectedTaskId, state.tasks[1].id);
  assert.equal(taskArchived.tasks[0].archived, true);
  assert.equal(taskArchived.workspaces, state.workspaces);
  const projectArchived = management.setProjectArchived(taskArchived, state.projects[0].id, true);
  assert.equal(projectArchived.selectedTaskId, state.tasks[1].id);
  assert.equal(projectArchived.tasks, taskArchived.tasks);
  assert.equal(management.activeWorkbenchTasks(projectArchived).length, 1);
  const restored = management.setProjectArchived(projectArchived, state.projects[0].id, false);
  assert.equal(restored.selectedTaskId, state.tasks[1].id);
  assert.equal(restored.tasks[0].archived, true);
  assert.equal(management.activeWorkbenchTasks(restored).length, 1);
  const all = management.setTaskArchived(restored, state.tasks[0].id, false);
  assert.equal(management.activeWorkbenchTasks(all).length, 2);
  assert.equal(management.setTaskArchived(all, state.tasks[0].id, false), all);
});

test('saved project address cannot be replaced and retiring it retains historical sessions', () => {
  const state = fixture(); const project = state.projects[0]; const before = plain(project); const original = project.locations[0];
  const labelOnly = model.replaceProjectLocation(project, original.id, state.hosts[0], '~/app/', 'New label');
  assert.equal(labelOnly.locations[0].id, original.id); assert.equal(labelOnly.locations[0].label, 'New label');
  assert.throws(() => model.replaceProjectLocation(project, original.id, state.hosts[1], '~/new', 'New checkout'), /新建项目/);
  assert.throws(() => model.replaceProjectLocation(project, original.id, state.hosts[0], '~/new', 'New checkout'), /新建项目/);
  const retired = model.retireProjectLocation(project, original.id);
  assert.equal(retired.locations.length, 1); assert.equal(retired.locations[0].directory, original.directory);
  assert.equal(retired.defaultLocationId, ''); assert.equal(model.activeProjectLocations(retired).length, 0);
  assert.equal(state.tasks[0].locationId, original.id); assert.deepEqual(plain(project), before);
  assert.equal(model.retireProjectLocation(retired, original.id), retired);
});

test('reactivating the exact same binding retains its identity and cannot add another checkout', () => {
  const state = fixture(); const project = state.projects[0]; const original = project.locations[0];
  const retired = model.retireProjectLocation(project, original.id);
  const revived = model.bindProjectLocation(retired, state.hosts[0], '~/app/', 'App again');
  assert.equal(revived.locations.length, 1); assert.equal(revived.locations[0].id, original.id);
  assert.notEqual(revived.locations[0].retired, true); assert.equal(revived.defaultLocationId, original.id);
  assert.throws(() => model.bindProjectLocation(retired, state.hosts[1], '~/app'), /一个项目/);
});

test('removed hosts remain readable but cannot create or bind new execution contexts', () => {
  const state = fixture();
  const removed = removal.removeSavedHost(state, state.hosts[0].id);
  const oldHost = removed.hosts[0]; const oldLocation = removed.projects[0].locations[0];
  assert.equal(hosts.isAvailableHost(oldHost), false);
  assert.equal(hosts.isAvailableHost(state.hosts[1]), true);
  assert.equal(oldHost.credentialId, undefined);
  assert.equal(oldLocation.retired, true);
  assert.equal(management.activeWorkbenchTasks(removed).length, 2, 'history must remain discoverable');
  assert.deepEqual(plain(removed.tasks), plain(state.tasks));
  assert.throws(() => model.newTask(oldHost, 'Task', 'P', '~/app'));
  assert.throws(() => model.bindProjectLocation(removed.projects[0], oldHost, '~/new'));
  assert.throws(() => model.newProjectTask(removed.projects[0], oldLocation, oldHost, 'Task'));
  const forged = { ...oldLocation, retired: false };
  assert.throws(() => model.newProjectTask(removed.projects[0], forged, state.hosts[0], 'Task'));
  assert.throws(() => model.newProjectTask({ ...state.projects[0], archived: true },
    state.projects[0].locations[0], state.hosts[0], 'Task'));
});

test('workspace show/hide preference survives all tool mutations independently of other workspaces', () => {
  const state = fixture(); let workspace = state.workspaces[0];
  const first = workspace.tabs[0].id;
  workspace = model.addTool(workspace, 'terminal'); assert.equal(workspace.toolsVisible, false);
  workspace = model.addTool(workspace, 'git'); assert.equal(workspace.toolsVisible, false);
  workspace = model.activateTool(workspace, first); assert.equal(workspace.toolsVisible, false);
  workspace = model.removeTool(workspace, first); assert.equal(workspace.toolsVisible, false);
  assert.equal(state.workspaces[1].toolsVisible, undefined);
});

test('history cleanup requires archive and keeps a workspace shared by another task', () => {
  const state = fixture();
  const sibling = model.newProjectTask(state.projects[0], state.projects[0].locations[0], state.hosts[0], 'Sibling');
  state.tasks.push(sibling);
  assert.throws(() => management.deleteArchivedTask(state, state.tasks[0].id), /先归档/);
  const archived = management.setTaskArchived(state, state.tasks[0].id, true);
  const next = management.deleteArchivedTask(archived, state.tasks[0].id);
  assert.equal(next.tasks.length, 2);
  assert.equal(next.workspaces.length, 2, 'sibling still references the same terminal workspace');
  assert.equal(next.workspaces[0].tabs[0].output, 'terminal history');
  const withoutSibling = management.deleteArchivedTask(management.setTaskArchived(next, sibling.id, true), sibling.id);
  assert.equal(withoutSibling.workspaces.length, 1);
  assert.equal(withoutSibling.workspaces[0].id, state.workspaces[1].id);
  assert.equal(withoutSibling.hosts.length, 2);
  assert.equal(management.deleteArchivedTask(withoutSibling, sibling.id), withoutSibling);
});

test('pin and unpin preserve work and selection, while archive clears pin without restoring it later', () => {
  const state = fixture(); const task = state.tasks[0]; const before = plain(state);
  const pinned = management.setTaskPinned(state, task.id, true);
  assert.equal(pinned.tasks[0].pinned, true); assert.equal(pinned.selectedTaskId, state.selectedTaskId);
  assert.equal(pinned.workspaces, state.workspaces); assert.deepEqual(plain(pinned.tasks[0].messages), before.tasks[0].messages);
  assert.equal(pinned.tasks[0].draft, task.draft); assert.deepEqual(plain(state), before);
  assert.equal(management.setTaskPinned(pinned, task.id, true), pinned);
  assert.equal(management.renameTask(pinned, task.id, 'Renamed').tasks[0].pinned, true);
  assert.equal(management.renameProject(pinned, task.projectId, 'New project name').tasks[0].pinned, true);
  const unpinned = management.setTaskPinned(pinned, task.id, false);
  assert.equal(unpinned.tasks[0].pinned, false); assert.equal(unpinned.selectedTaskId, state.selectedTaskId);
  const archived = management.setTaskArchived(pinned, task.id, true);
  assert.equal(archived.tasks[0].pinned, false); assert.equal(archived.selectedTaskId, state.tasks[1].id);
  assert.equal(management.setTaskArchived(archived, task.id, false).tasks[0].pinned, false);
  assert.throws(() => management.setTaskPinned(archived, task.id, true), /未归档/);
  assert.throws(() => management.setTaskPinned(state, state.tasks[1].id, true), /已开始/);
});

test('restoring a session in an archived project requires restoring its parent and retains sibling archives', () => {
  const state = fixture(); const task = state.tasks[0];
  const archived = management.setProjectArchived(management.setTaskArchived(state, task.id, true), task.projectId, true);
  assert.throws(() => management.setTaskArchived(archived, task.id, false), /先恢复所属项目/);
  const projectRestored = management.setProjectArchived(archived, task.projectId, false);
  assert.equal(projectRestored.tasks[0].archived, true);
  assert.equal(management.setTaskArchived(projectRestored, task.id, false).tasks[0].archived, false);
});

test('project cleanup retains workspaces referenced by other projects and unrelated orphan workspaces', () => {
  const state = fixture();
  const otherProject = model.bindProjectLocation(model.newProject('Shared checkout'), state.hosts[0], '~/app');
  const otherTask = model.newProjectTask(otherProject, otherProject.locations[0], state.hosts[0], 'Keep me');
  state.projects.push(otherProject); state.tasks.push(otherTask);
  state.workspaces.push(model.newWorkspace(state.hosts[0].id, '~/unrelated-orphan'));
  const before = plain(state);
  assert.throws(() => management.deleteArchivedProject(state, state.projects[0].id), /先归档/);
  const archived = management.setProjectArchived(state, state.projects[0].id, true);
  assert.doesNotThrow(() => management.deleteArchivedTask(archived, state.tasks[0].id));
  const next = management.deleteArchivedProject(archived, state.projects[0].id);
  assert.equal(next.projects.length, 2); assert.equal(next.tasks.length, 2);
  assert.equal(next.selectedTaskId, state.tasks[1].id);
  assert.deepEqual(plain(next.workspaces.map(workspace => workspace.directory)), ['~/app', '~/other', '~/unrelated-orphan']);
  assert.deepEqual(plain(state), before);
});
