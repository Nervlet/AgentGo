import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const changes = loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': model });
const { ApplicationWorkbench } = loadEts('entry/src/main/ets/core/application/ApplicationWorkbench.ets', { '../workspace/WorkbenchModels': model });
const { ApplicationManagement } = loadEts('entry/src/main/ets/core/application/ApplicationManagement.ets', {
  '../workspace/WorkbenchModels': model, '../workspace/WorkbenchManagement': changes,
  '../workspace/Onboarding': loadEts('entry/src/main/ets/core/workspace/Onboarding.ets', { './WorkbenchModels': model }),
  '../workspace/TerminalHandoff': loadEts('entry/src/main/ets/core/workspace/TerminalHandoff.ets', { './WorkbenchModels': model })
});
const copy = value => JSON.parse(JSON.stringify(value));
const tick = () => new Promise(resolve => setImmediate(resolve));
const deferred = () => { let resolve, reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no; }); return { promise, resolve, reject }; };
const host = { id: 'host', name: 'Server', hostname: 'example.test', port: 22, username: 'user', authentication: 'privateKey' };
const readyFile = id => ({ id, name: 'photo.png', size: 1, transferred: 1, status: 'ready', remotePath: '/repo/photo.png', target: 'server', error: '' });
function remoteState() {
  const project = model.bindProjectLocation(model.newProject('Project'), host, '/repo');
  const task = model.newProjectTask(project, project.locations[0], host, 'Conversation'); task.draft = 'first prompt';
  return { ...model.emptyWorkbench(), hosts: [host], projects: [project], tasks: [task] };
}
async function harness(initial = model.emptyWorkbench()) {
  const writes = []; let saving = async () => {};
  const workbench = new ApplicationWorkbench({ load: async () => copy(initial), save: async state => { writes.push(copy(state)); await saving(state); } });
  await workbench.load();
  const service = new ApplicationManagement({ snapshot: () => workbench.snapshot(), commit: (base, next) => workbench.commit(base, next),
    ready: () => workbench.isReady(), deleteSessions: async () => {} });
  return { service, workbench, writes, onSave: value => { saving = value; },
    edit(id, patch) { const state = workbench.snapshot(); workbench.stage({ ...state, tasks: state.tasks.map(task => task.id === id ? { ...task, ...patch } : task) }); } };
}

test('concurrent session shortcuts wait for persistence and reuse one fresh draft without duplicate creation', async () => {
  const h = await harness(), gate = deferred(); h.onSave(() => gate.promise);
  const first = h.service.createSession(undefined, undefined, true);
  let secondFinished = false;
  const second = h.service.createSession(undefined, undefined, true).then(task => { secondFinished = true; return task; });
  await tick(); assert.equal(h.writes.length, 1); assert.equal(secondFinished, false);
  const stagedId = h.workbench.snapshot().tasks[0].id;
  gate.resolve(); const [one, two] = await Promise.all([first, second]);
  assert.equal(one.id, stagedId); assert.equal(two.id, one.id); assert.equal(h.writes.length, 1);
  assert.equal(h.workbench.durableSnapshot().tasks.length, 1);
  const explicit = await h.service.createSession(undefined, 'Agent task');
  assert.notEqual(explicit.id, one.id); assert.equal(h.workbench.snapshot().tasks.length, 2);
});

test('failed creation rolls back its unpublished task and does not poison the next serialized shortcut', async () => {
  const h = await harness(), gate = deferred(); let saves = 0;
  h.onSave(() => ++saves === 1 ? gate.promise : Promise.resolve());
  const failed = h.service.createSession(undefined, undefined, true), failure = assert.rejects(failed, /disk full/);
  const next = h.service.createSession(undefined, undefined, true);
  await tick(); const failedId = h.workbench.snapshot().tasks[0].id;
  gate.reject(Error('disk full')); await failure;
  const recovered = await next;
  assert.notEqual(recovered.id, failedId); assert.equal(h.workbench.snapshot().tasks.length, 1);
  assert.equal(h.workbench.durableSnapshot().tasks[0].id, recovered.id); assert.equal(saves, 2);
});

test('draft reuse keeps the selected global or exact project input and never reuses a submitted fork', async () => {
  const initial = remoteState(), project = initial.projects[0], global = model.newGlobalTask(), selectedGlobal = model.newGlobalTask();
  global.draft = 'older global draft'; selectedGlobal.draft = 'selected input';
  const remote = initial.tasks[0]; remote.attachments = [readyFile('file-1')];
  const submittedBranch = { ...remote, id: 'submitted-branch', forkOrigin: { sourceTaskId: remote.id, messageId: 'msg', contextReady: true } };
  const wrongDirectory = { ...remote, id: 'other-directory', directory: '/other', draft: 'keep unrelated input' };
  const h = await harness({ ...initial, tasks: [submittedBranch, wrongDirectory, remote, global, selectedGlobal] });
  const phone = await h.service.createSession(undefined, undefined, true, selectedGlobal.id);
  const projectDraft = await h.service.createSession(project.id, undefined, true, submittedBranch.id);
  assert.equal(phone.id, selectedGlobal.id); assert.equal(phone.draft, 'selected input');
  assert.equal(projectDraft.id, remote.id); assert.equal(projectDraft.attachments[0].id, 'file-1');
  assert.equal(h.writes.length, 0); assert.equal(h.workbench.snapshot().tasks.length, 5);
});

test('an explicit title on a reused draft is persisted while retaining its input and attachments', async () => {
  const initial = remoteState(), task = initial.tasks[0]; task.attachments = [readyFile('file-1')];
  const h = await harness(initial);
  const result = await h.service.createSession(initial.projects[0].id, 'Named retained draft', true, task.id);
  assert.equal(result.id, task.id); assert.equal(h.workbench.snapshot().tasks.length, 1);
  assert.equal(h.workbench.durableSnapshot().tasks[0].title, 'Named retained draft');
  assert.equal(h.workbench.snapshot().tasks[0].draft, 'first prompt'); assert.equal(h.workbench.snapshot().tasks[0].attachments[0].id, 'file-1');
});

test('a durable job session identity is reused exactly and rejects an archived or differently bound collision', async () => {
  const initial = remoteState(), projectId = initial.projects[0].id;
  const h = await harness(initial);
  const created = await h.service.createSession(projectId, 'Delegated worker', false, '', 'job-session-stable');
  h.edit(created.id, { draft: 'input typed after recovery', status: 'running' });
  const writes = h.writes.length;
  const recovered = await h.service.createSession(projectId, 'Delegated worker', false, '', 'job-session-stable');
  assert.equal(recovered.id, created.id); assert.equal(recovered.draft, 'input typed after recovery');
  assert.equal(h.workbench.snapshot().tasks.filter(task => task.id === created.id).length, 1); assert.equal(h.writes.length, writes);
  await assert.rejects(h.service.createSession('different-project', 'Delegated worker', false, '', created.id), /发生变化/);
  h.edit(created.id, { archived: true });
  await assert.rejects(h.service.createSession(projectId, 'Delegated worker', false, '', created.id), /发生变化/);
});

test('late acknowledgments cannot overwrite newer send order or input typed after both requests began', async () => {
  const initial = remoteState(), task = initial.tasks[0]; task.lastSentOrder = 10;
  const h = await harness(initial), first = deferred(), second = deferred();
  const sendingOne = h.service.sendAndRemember(h.workbench.snapshot().tasks[0], () => first.promise);
  h.edit(task.id, { draft: 'second prompt' });
  const sendingTwo = h.service.sendAndRemember(h.workbench.snapshot().tasks[0], () => second.promise);
  const later = { draft: 'typed after both requests', attachments: [readyFile('new-file')], messages: [{ id: 'stream', role: 'assistant', text: 'new output', time: 'now' }] };
  h.edit(task.id, later);
  second.resolve(); await sendingTwo;
  const newestOrder = h.workbench.snapshot().tasks[0].lastSentOrder;
  first.resolve(); await sendingOne;
  const current = h.workbench.snapshot().tasks[0];
  assert.equal(current.lastSentOrder, newestOrder); assert.ok(newestOrder > 10); assert.equal(h.writes.length, 1);
  assert.equal(current.draft, later.draft); assert.equal(current.attachments[0].id, 'new-file'); assert.equal(current.messages[0].text, 'new output');
});

test('different sessions retain click order even when their sends finish in the opposite order', async () => {
  const initial = remoteState(), older = initial.tasks[0], newer = model.newGlobalTask(); newer.draft = 'phone prompt';
  initial.tasks.push(newer); const h = await harness(initial), first = deferred(), second = deferred();
  const one = h.service.sendAndRemember(h.workbench.snapshot().tasks[0], () => first.promise);
  const two = h.service.sendAndRemember(h.workbench.snapshot().tasks[1], () => second.promise);
  second.resolve(); await two; first.resolve(); await one;
  const result = h.workbench.snapshot().tasks;
  assert.ok(result.find(task => task.id === newer.id).lastSentOrder > result.find(task => task.id === older.id).lastSentOrder);
});

test('failed sends and empty input do not publish successful-send order; attachment-only sends do', async () => {
  const initial = remoteState(), task = initial.tasks[0]; task.lastSentOrder = 7;
  const h = await harness(initial);
  await assert.rejects(h.service.sendAndRemember(h.workbench.snapshot().tasks[0], async () => { throw Error('send failed'); }), /send failed/);
  assert.equal(h.workbench.snapshot().tasks[0].lastSentOrder, 7); assert.equal(h.writes.length, 0);
  h.edit(task.id, { draft: '', attachments: [] }); let called = false;
  await h.service.sendAndRemember(h.workbench.snapshot().tasks[0], async () => { called = true; });
  assert.equal(called, true); assert.equal(h.workbench.snapshot().tasks[0].lastSentOrder, 7); assert.equal(h.writes.length, 0);
  h.edit(task.id, { attachments: [readyFile('file-only')] });
  await h.service.sendAndRemember(h.workbench.snapshot().tasks[0], async () => {});
  assert.ok(h.workbench.snapshot().tasks[0].lastSentOrder > 7); assert.equal(h.writes.length, 1);
});

test('explicit replay intent records order with an empty composer only when its native completion guard still accepts it', async () => {
  const initial = remoteState(), task = initial.tasks[0]; task.draft = ''; task.lastSentOrder = 5;
  const h = await harness(initial), events = [];
  await h.service.sendAndRemember(h.workbench.snapshot().tasks[0], async () => events.push('accepted'), true,
    () => { events.push('guard'); return false; });
  assert.deepEqual(events, ['accepted', 'guard']); assert.equal(h.writes.length, 0);
  assert.equal(h.workbench.snapshot().tasks[0].lastSentOrder, 5);
  await h.service.sendAndRemember(h.workbench.snapshot().tasks[0], async () => {}, true, () => true);
  assert.ok(h.workbench.durableSnapshot().tasks[0].lastSentOrder > 5);
  assert.equal(h.workbench.snapshot().tasks[0].draft, '');
});

test('an acknowledgment cannot recreate a deleted task or update an archived or rebound task', async t => {
  for (const change of ['deleted', 'archived', 'host', 'directory']) await t.test(change, async () => {
    const h = await harness(remoteState()), task = copy(h.workbench.snapshot().tasks[0]), accepted = deferred();
    const sending = h.service.sendAndRemember(task, () => accepted.promise);
    if (change === 'deleted') h.workbench.stage({ ...h.workbench.snapshot(), tasks: [] });
    else h.edit(task.id, change === 'archived' ? { archived: true } : change === 'host' ? { hostId: 'different-host' } : { directory: '/different-checkout' });
    accepted.resolve(); await sending;
    assert.equal(h.writes.length, 0);
    assert.equal(h.workbench.snapshot().tasks[0]?.lastSentOrder, undefined);
    if (change === 'deleted') assert.equal(h.workbench.snapshot().tasks.length, 0);
  });
});

test('failed order persistence rolls back the order and keeps drafts edited while storage was pending', async () => {
  const initial = remoteState(), task = initial.tasks[0]; task.lastSentOrder = 3;
  const h = await harness(initial), gate = deferred(); h.onSave(() => gate.promise);
  const sending = h.service.sendAndRemember(h.workbench.snapshot().tasks[0], async () => {});
  const failure = assert.rejects(sending, /disk full/);
  await tick(); h.edit(task.id, { draft: 'typed during persistence', messages: [{ id: 'new', role: 'assistant', text: 'live output', time: 'now' }] });
  gate.reject(Error('disk full')); await failure;
  assert.equal(h.workbench.snapshot().tasks[0].lastSentOrder, 3);
  assert.equal(h.workbench.snapshot().tasks[0].draft, 'typed during persistence');
  assert.equal(h.workbench.snapshot().tasks[0].messages[0].text, 'live output');
});
