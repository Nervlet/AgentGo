import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const management = loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': model });
const removal = loadEts('entry/src/main/ets/core/ssh/HostRemoval.ets');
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

test('project archive selects started sessions and preserves drafts; single recovery never restores siblings', () => {
  const state = fixture(); const project = state.projects[0];
  const sibling = model.newProjectTask(project, project.locations[0], state.hosts[0], 'Sibling');
  sibling.messages = state.tasks[0].messages.slice(); sibling.pinned = true;
  const draft = model.newProjectTask(project, project.locations[0], state.hosts[0], 'Draft'); draft.draft = 'keep';
  state.tasks.push(sibling, draft); const before = plain(state);
  const ids = management.projectArchiveTargets(state, project.id, true).map(task => task.id);
  assert.deepEqual(plain(ids), [state.tasks[0].id, sibling.id]);
  const archived = management.setTasksArchived(state, ids, true);
  assert.equal(archived.projects, state.projects); assert.equal(archived.workspaces, state.workspaces);
  assert.equal(archived.tasks.find(task => task.id === sibling.id).pinned, false);
  assert.equal(archived.tasks.find(task => task.id === draft.id).archived, undefined);
  const restored = management.setTaskArchived(archived, state.tasks[0].id, false);
  assert.equal(restored.tasks[0].archived, false); assert.equal(restored.tasks.find(task => task.id === sibling.id).archived, true);
  assert.equal(restored.selectedTaskId, archived.selectedTaskId); assert.deepEqual(plain(state), before);
  assert.equal(management.setTaskArchived(restored, state.tasks[0].id, false), restored);
});

test('saved project binding cannot move and host removal clears only its local project and history', () => {
  const state = fixture(); const project = state.projects[0]; const before = plain(state); const original = project.locations[0];
  assert.equal(model.bindProjectLocation(project, state.hosts[0], '~/app/'), project);
  assert.throws(() => model.bindProjectLocation(project, state.hosts[1], '~/app'), /新建项目/);
  assert.throws(() => model.bindProjectLocation(project, state.hosts[0], '~/new'), /新建项目/);
  const removed = removal.removeSavedHost(state, original.hostId);
  assert.deepEqual(plain(removed.projects), [before.projects[1]]);
  assert.deepEqual(plain(removed.tasks), [before.tasks[1]]); assert.deepEqual(plain(state), before);
  assert.equal(removal.removeSavedHost(removed, original.hostId), removed);
});

test('a retired binding cannot be reactivated or reassigned', () => {
  const state = fixture(); const retired = { ...state.projects[0], defaultLocationId: '',
    locations: state.projects[0].locations.map(location => ({ ...location, retired: true })) };
  const before = plain(retired);
  assert.throws(() => model.bindProjectLocation(retired, state.hosts[0], '~/app/'), /新建项目/);
  assert.throws(() => model.bindProjectLocation(retired, state.hosts[1], '~/app'), /新建项目/);
  assert.deepEqual(plain(retired), before);
});

test('removed hosts remain readable but cannot create or bind new execution contexts', () => {
  const state = fixture();
  const removed = { ...state, hosts: [{ ...state.hosts[0], removed: true, credentialId: undefined }, state.hosts[1]],
    projects: [{ ...state.projects[0], defaultLocationId: '', locations: state.projects[0].locations.map(location => ({ ...location, retired: true })) }, state.projects[1]] };
  const oldHost = removed.hosts[0]; const oldLocation = removed.projects[0].locations[0];
  assert.equal(oldHost.removed, true);
  assert.equal(removed.hosts[1], state.hosts[1]);
  assert.equal(oldHost.credentialId, undefined);
  assert.equal(oldLocation.retired, true);
  assert.deepEqual(plain(removed.tasks), plain(state.tasks));
  assert.throws(() => model.newTask(oldHost, 'Task', 'P', '~/app'));
  assert.throws(() => model.bindProjectLocation(removed.projects[0], oldHost, '~/new'));
  assert.throws(() => model.newProjectTask(removed.projects[0], oldLocation, oldHost, 'Task'));
  const forged = { ...oldLocation, retired: false };
  assert.throws(() => model.newProjectTask(removed.projects[0], forged, state.hosts[0], 'Task'));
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

test('undoing archive checks the logical project location while preserving a session checkout', () => {
  const state = fixture();
  const task = state.tasks[0];
  task.projectDirectory = task.directory;
  task.directory = '~/app/.worktrees/test';
  const archived = management.setTaskArchived(state, task.id, true);
  assert.equal(management.setTaskArchived(archived, task.id, false).tasks[0].directory, task.directory);
  archived.projects[0].locations[0].retired = true;
  assert.throws(() => management.setTaskArchived(archived, task.id, false));
});

test('live offline connections restore organization; removed connections and incomplete deletions cannot restore', () => {
  const state = fixture(); const task = state.tasks[0];
  const archived = management.setTaskArchived(state, task.id, true);
  assert.equal(management.setTaskArchived(archived, task.id, false).tasks[0].archived, false);
  const removed = { ...archived, hosts: archived.hosts.map(host => ({...host, removed: true})) };
  assert.throws(() => management.setTaskArchived(removed, task.id, false), /连接已移除/);
  archived.tasks[0].deletion = { stage: 'local_pending' };
  assert.throws(() => management.setTaskArchived(archived, task.id, false), /继续清理/);
  assert.throws(() => management.renameTask(archived, task.id, 'No'), /继续清理/);
});

test('project cleanup retains workspaces referenced by other projects and unrelated orphan workspaces', () => {
  const state = fixture();
  const otherProject = model.bindProjectLocation(model.newProject('Shared checkout'), state.hosts[0], '~/app');
  const otherTask = model.newProjectTask(otherProject, otherProject.locations[0], state.hosts[0], 'Keep me');
  state.projects.push(otherProject); state.tasks.push(otherTask);
  state.workspaces.push(model.newWorkspace(state.hosts[0].id, '~/unrelated-orphan'));
  const before = plain(state);
  assert.throws(() => management.deleteArchivedTask(state, state.tasks[0].id), /先归档/);
  const archived = management.setTaskArchived(state, state.tasks[0].id, true);
  assert.doesNotThrow(() => management.deleteArchivedTask(archived, state.tasks[0].id));
  const next = management.deleteArchivedTask(archived, state.tasks[0].id);
  assert.equal(next.projects.length, 2); assert.equal(next.tasks.length, 2);
  assert.equal(next.selectedTaskId, state.tasks[1].id);
  assert.deepEqual(plain(next.workspaces.map(workspace => workspace.directory)), ['~/app', '~/other', '~/unrelated-orphan']);
  assert.deepEqual(plain(state), before);
});

test('last-record deletion removes only its project binding; drafts and newly created empty projects keep their bindings', () => {
  const state = fixture(); const task = state.tasks[0]; const project = state.projects[0];
  const empty = model.bindProjectLocation(model.newProject('New'), state.hosts[0], '~/new'); state.projects.push(empty);
  const archived = management.setTaskArchived(state, task.id, true);
  const last = management.deleteArchivedTask(archived, task.id);
  assert.equal(last.projects.some(item => item.id === project.id), false); assert.equal(last.projects.some(item => item.id === empty.id), true);
  const draft = model.newProjectTask(project, project.locations[0], state.hosts[0], 'Unsent'); draft.draft = 'keep';
  archived.tasks.push(draft); const retained = management.deleteArchivedTask(archived, task.id);
  assert.equal(retained.projects.some(item => item.id === project.id), true); assert.equal(retained.tasks.find(item => item.id === draft.id).draft, 'keep');
  assert.equal(retained.workspaces.some(item => item.directory === project.locations[0].directory), true);
});
test('bulk archive validates all selected sessions before exposing any new state', () => {
  const state = fixture(); state.tasks[1].status = 'running'; const before = plain(state);
  assert.throws(() => management.setTasksArchived(state, state.tasks.map(task => task.id), true), /仍在执行/);
  assert.deepEqual(plain(state), before);
});

test('restoring into an empty workbench does not select the session or resume its saved run', () => {
  const state = fixture(); state.tasks.forEach(task => { task.archived = true; }); state.selectedTaskId = '';
  state.tasks[0].status = 'running'; const restored = management.setTaskArchived(state, state.tasks[0].id, false);
  assert.equal(restored.selectedTaskId, ''); assert.equal(restored.tasks[0].status, 'running');
  assert.equal(restored.tasks[1].archived, true); assert.equal(restored.workspaces, state.workspaces);
});
