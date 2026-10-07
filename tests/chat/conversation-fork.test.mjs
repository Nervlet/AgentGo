import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { voiceInputHarness } from '../helpers/voice-input-harness.mjs';
const models = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const management = loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': models });
const attachments = loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets');
const { attachmentTarget } = attachments;
const { emptyVoiceInputState } = voiceInputHarness().module;
const plain = value => JSON.parse(JSON.stringify(value));
const attachment = id => ({ id, name: id + '.txt', size: 1, transferred: 1, status: 'ready', remotePath: '/tmp/' + id, target: 'host', error: '' });
function harness(failure, state) {
  const events = [], saved = [], enabled = new Set(); let nextTarget = 0;
  const original = { id: 'source', scope: 'project', locationId: 'location', title: 'Original', projectId: 'project', hostId: 'host', directory: '/workspace', draft: 'Original draft', status: 'completed',
    attachments: [attachment('original-file')], messages: [{ id: 'agent-user-1', role: 'user', text: 'Historical question' }] };
  const manager = { isEnabled: id => enabled.has(id), view: () => ({ capabilities: ['session.edit'], busy: false }),
    async connect(task) { events.push(['connect', task.id]); if (failure === 'connect') throw Error('offline'); },
    async fork(task, host, id, target) { events.push(['fork', target.id, id]); if (failure === 'preflight') throw Error('preflight');
      enabled.add(target.id); if (failure === 'uncertain') throw Error('lost ACK'); return 'Historical question'; },
    async send(task) { events.push(['send', task.id, task.draft]); if (failure === 'send') throw Error('send reply lost'); },
    acknowledgeForkDraft: id => events.push(['ack', id]) };
  const { ApplicationForks } = loadEts('entry/src/main/ets/core/application/ApplicationForks.ets', {
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID } },
    '../agent/AgentRuntime': { AgentRuntime: { manager: () => manager } },
    '../agent/local/LocalAgentRuntime': { LocalAgentRuntime: { manager: () => manager } },
    '../workspace/WorkbenchModels': { ...models, newProjectTask: (project, location, host, title) => ({
      id: 'branch-' + (++nextTarget), scope: 'project', title, hostId: host.id, directory: location.directory,
      locationId: location.id, projectId: project.id, draft: '', status: 'idle', messages: [] }) },
    '../workspace/WorkbenchManagement': management, '../workspace/TaskAttachment': attachments,
    '../workspace/SessionDeletion': { sessionDeletionPending: (_id, task) => !!task?.deletion }
  });
  const p = { hosts: [{ id: 'host', hostname: 'machine', port: 22, username: 'user' }], tasks: state?.tasks ?? [original],
    projects: [{ id: 'project', locations: [{ id: 'location', hostId: 'host', directory: '/workspace' }] }],
    selectedTaskId: state?.selectedTaskId ?? 'source', forkBusy: false, voiceInput: emptyVoiceInputState(), attachmentBusy: false, attachmentPicking: false,
    store: { async save(value) { events.push(['save', value.tasks.map(t => t.id)]); saved.push(plain(value)); } },
    task() { return this.tasks.find(t => t.id === this.selectedTaskId); }, host: () => ({ id: 'host' }), sessionLocation: () => ({ id: 'location' }),
    snapshot() { return { tasks: this.tasks, selectedTaskId: this.selectedTaskId }; },
    updateTask(task) { this.tasks = this.tasks.map(t => t.id === task.id ? task : t); },
    attachmentFiles: () => ({ remove: id => events.push(['remove', id]) }),
    cancelAttachmentUploads() { this.attachmentBusy = false; },
    revealProject() {}, rememberRecentTask() {}, saveSoon() { events.push(['saveSoon']); }, toast: message => events.push(['toast', message]) };
  const context = { snapshot: () => ({ ...models.emptyWorkbench(), ...p.snapshot(), hosts: p.hosts, projects: p.projects }), ready: () => true,
    beforeInput: () => {}, send: async (_task, operation) => operation(),
    commit: async (_base, next) => { p.tasks = next.tasks; await p.store.save(p.snapshot()); },
    removeAttachment: async id => { p.attachmentFiles().remove(id); }, selectSession: id => { p.selectedTaskId = id; } };
  const forks = new ApplicationForks(context);
  Object.assign(p, {
    async forkAgent(messageId, editing = false) {
      if (this.forkBusy || this.attachmentBusy || this.attachmentPicking) return;
      this.forkBusy = true; try { await forks.preview(this.task().id, messageId, editing); }
      catch (error) { this.toast(error.message); } finally { this.forkBusy = false; }
    },
    async cancelForkPreview() {
      if (this.forkBusy || !this.task()?.forkDraft) return;
      try { await forks.cancelPreview(this.task().id); } catch (error) { this.toast(error.message); }
    },
    removeUnreferencedAttachment(id) {
      if (this.tasks.some(task => (task.attachments ?? []).concat(task.forkDraft?.originalAttachments ?? []).some(file => file.id === id))) return;
      this.attachmentFiles().remove(id);
    },
    async send() {
      if (this.forkBusy || this.voiceInput.busy) return;
      const task = this.task(); this.forkBusy = true;
      try {
        if (task.forkDraft?.editing) await forks.sendEdited(task.id);
        else if (task.forkDraft) await forks.sendFork(task.id);
        else { if (task.forkOrigin && !task.forkOrigin.contextReady) await forks.prepareTarget(task.id);
          await manager.send(this.task(), this.host()); }
      } catch (error) { this.toast(error.message); } finally { this.forkBusy = false; }
    }
  });
  return { p, events, saved, original, enabled, manager, forks, context };
}

test('successful-send ordering is captured by the shared wrapper before fork and edit sends await runtime work', async () => {
  const { p, forks, context, events, manager } = harness();
  context.send = async (task, operation) => { events.push(['order', task.id]); await operation(); };
  await p.forkAgent('agent-user-1'); await p.send();
  assert.ok(events.findIndex(event => event[0] === 'order') < events.findIndex(event => event[0] === 'send'));
  const source = p.tasks.find(task => task.id === 'source'); source.messages[0].piEntryId = 'edit-entry';
  await forks.preview(source.id, 'agent-user-1', true); events.length = 0;
  await forks.sendEdited(source.id);
  assert.deepEqual(events.map(event => event[0]), ['order', 'send']);
});

test('CodeMode prepares the same native review draft without allocating a target or sending', async () => {
  const { p, forks, events } = harness();
  const result = JSON.parse(await forks.execute('prepare_session_fork', { sessionId: 'source', messageId: 'user-1' }, 'phone-assistant'));
  assert.equal(result.requiresInteraction, true); assert.equal(result.sent, false); assert.equal(p.tasks.length, 1);
  assert.equal(p.task().forkDraft.originalDraft, 'Original draft');
  assert.equal(events.some(event => ['fork', 'connect', 'send'].includes(event[0])), false);
  await forks.execute('cancel_session_fork', { sessionId: 'source' }, 'phone-assistant');
  assert.equal(p.task().draft, 'Original draft');
  await assert.rejects(forks.execute('prepare_session_fork', { sessionId: 'source', messageId: 'user-1' }, 'source'), /自身/);
});

test('a message loaded by a history tool can open a preview while its UI projection is absent', async () => {
  const { p, forks, manager } = harness();
  manager.view = () => ({ busy: false, capabilities: ['session.edit'], snapshot: { messages: [{ id: 'older-message', role: 'user',
    text: 'Loaded historical input', createdAt: '2026-10-07', piEntryId: 'older-entry' }] } });
  await forks.execute('prepare_session_fork', { sessionId: 'source', messageId: 'older-message' }, 'phone-assistant');
  assert.equal(p.task().draft, 'Loaded historical input');
  assert.equal(p.task().forkDraft.messageId, 'agent-older-message');
});

test('fork click opens a persisted local preview without target, RPC or source input loss', async () => {
  const { p, events, saved, original } = harness(); await p.forkAgent('agent-user-1');
  assert.equal(p.tasks.length, 1); assert.equal(p.selectedTaskId, 'source');
  assert.equal(p.task().draft, 'Historical question'); assert.equal(p.task().forkDraft.messageId, 'agent-user-1');
  assert.equal(p.task().forkDraft.originalDraft, 'Original draft'); assert.equal(p.task().attachments.length, 0);
  assert.equal(original.draft, 'Original draft'); assert.equal(original.attachments.length, 1);
  assert.deepEqual(events.map(e => e[0]), ['save']); assert.equal(saved[0].tasks.length, 1);
  assert.equal(p.forkBusy, false);
});

test('cancel restores the original draft and attachments and removes only unreferenced preview files', async () => {
  const { p, events } = harness(); await p.forkAgent('agent-user-1');
  p.task().draft = 'Edited branch'; p.task().attachments = [attachment('preview-file')];
  await p.cancelForkPreview();
  assert.equal(p.task().draft, 'Original draft'); assert.equal(p.task().forkDraft, undefined);
  assert.equal(p.task().attachments[0].id, 'original-file');
  assert.deepEqual(events.filter(e => e[0] === 'remove'), [['remove', 'preview-file']]);
  assert.ok(!events.some(e => ['fork', 'connect', 'send'].includes(e[0])));
});

test('the original attachment stays retained while previewing and after task switches', async () => {
  const { p, events } = harness(); await p.forkAgent('agent-user-1');
  p.removeUnreferencedAttachment('original-file'); assert.ok(!events.some(e => e[0] === 'remove'));
  p.tasks.push({ id: 'other', draft: 'Other draft', messages: [] }); p.selectedTaskId = 'other';
  assert.equal(p.tasks[0].forkDraft.originalDraft, 'Original draft'); p.selectedTaskId = 'source'; await p.cancelForkPreview();
  assert.equal(p.task().attachments[0].id, 'original-file');
});

test('preview edits and the original input survive app restart without creating a branch', async () => {
  const h = harness(); await h.p.forkAgent('agent-user-1'); h.p.task().draft = 'Edited branch';
  await h.p.store.save(h.p.snapshot()); const reopened = harness(undefined, h.saved.at(-1));
  assert.equal(reopened.p.task().draft, 'Edited branch'); assert.equal(reopened.p.tasks.length, 1);
  await reopened.p.cancelForkPreview(); assert.equal(reopened.p.task().draft, 'Original draft');
  assert.equal(reopened.events.filter(e => e[0] === 'fork').length, 0);
});

test('first Send saves a stable target before forking real context and sends the edited prompt once', async () => {
  const { p, events, saved, original } = harness(); await p.forkAgent('agent-user-1');
  p.task().draft = 'Edited question'; p.task().attachments = [attachment('branch-file')]; await p.send();
  const rpcIndex = events.findIndex(e => e[0] === 'fork');
  const targetSave = saved.find(s => s.tasks.some(t => t.id === 'branch-1'));
  assert.equal(targetSave.tasks.find(t => t.id === 'source').forkDraft.targetTaskId, 'branch-1');
  assert.ok(events.slice(0, rpcIndex).some(e => e[0] === 'save' && e[1].includes('branch-1')));
  assert.deepEqual(events.filter(e => e[0] === 'fork'), [['fork', 'branch-1', 'user-1']]);
  assert.deepEqual(events.filter(e => e[0] === 'send'), [['send', 'branch-1', 'Edited question']]);
  assert.equal(p.selectedTaskId, 'branch-1'); assert.equal(p.task().forkOrigin.contextReady, true);
  assert.equal(p.task().attachments[0].id, 'branch-file');
  const source = p.tasks.find(t => t.id === 'source'); assert.equal(source.draft, 'Original draft');
  assert.equal(source.attachments[0].id, 'original-file'); assert.equal(source.forkDraft, undefined);
  assert.equal(original.draft, 'Original draft');
});

test('definite preflight failure retains the editable preview and removes the unpublished target', async () => {
  const { p, events } = harness('preflight'); await p.forkAgent('agent-user-1'); p.task().draft = 'Edited'; await p.send();
  assert.deepEqual(Array.from(p.tasks, t => t.id), ['source']); assert.equal(p.selectedTaskId, 'source');
  assert.equal(p.task().draft, 'Edited'); assert.equal(p.task().forkDraft.targetTaskId, undefined);
  assert.ok(!events.some(e => e[0] === 'send')); assert.equal(p.forkBusy, false);
});

test('lost fork ACK keeps one target for reconnect, restores original input and never sends automatically', async () => {
  const { p, events } = harness('uncertain'); await p.forkAgent('agent-user-1'); p.task().draft = 'Edited'; await p.send();
  assert.equal(p.selectedTaskId, 'branch-1'); assert.equal(p.task().draft, 'Edited');
  assert.equal(p.task().forkOrigin.contextReady, false); assert.equal(p.task().status, 'waiting');
  assert.equal(p.tasks.find(t => t.id === 'source').draft, 'Original draft');
  assert.equal(events.filter(e => e[0] === 'send').length, 0);
  await p.send();
  assert.equal(events.filter(e => e[0] === 'fork').length, 1);
  assert.deepEqual(events.filter(e => e[0] === 'send'), [['send', 'branch-1', 'Edited']]);
  assert.ok(events.some(e => e[0] === 'connect' && e[1] === 'branch-1'));
});

test('restart between saving target and routing fork reuses that target and never resumes it contextless', async () => {
  const h = harness(); await h.p.forkAgent('agent-user-1'); h.p.task().draft = 'Edited'; await h.p.send();
  const staged = h.saved.find(s => s.tasks.some(t => t.id === 'branch-1') && s.tasks.find(t => t.id === 'source').forkDraft);
  const resumed = harness(undefined, staged); await resumed.p.send();
  assert.deepEqual(resumed.events.filter(e => e[0] === 'fork'), [['fork', 'branch-1', 'user-1']]);
  assert.equal(resumed.events.find(e => e[0] === 'connect')[1], 'source');
  assert.equal(resumed.p.tasks.filter(t => t.forkOrigin).length, 1);
  assert.deepEqual(resumed.events.filter(e => e[0] === 'send'), [['send', 'branch-1', 'Edited']]);
});

test('a failed first model send retains the confirmed branch and edited prompt without reforking', async () => {
  const { p, events } = harness('send'); await p.forkAgent('agent-user-1'); p.task().draft = 'Edited'; await p.send();
  assert.equal(p.selectedTaskId, 'branch-1'); assert.equal(p.task().forkOrigin.contextReady, true);
  assert.equal(p.task().draft, 'Edited'); await p.send(); assert.equal(events.filter(e => e[0] === 'fork').length, 1);
});

test('busy preview cannot be changed or cancelled during its transfer', async () => {
  const { p } = harness(); await p.forkAgent('agent-user-1'); p.forkBusy = true;
  await p.cancelForkPreview(); await p.forkAgent('agent-user-1'); await p.send();
  assert.equal(p.task().forkDraft.messageId, 'agent-user-1'); assert.equal(p.tasks.length, 1);
});


test('a draft edited in another task during target persistence is not overwritten by the staged snapshot', async () => {
  const { p } = harness(); p.tasks.push({ id: 'other', draft: 'Before', messages: [] });
  await p.forkAgent('agent-user-1'); const save = p.store.save; let edited = false;
  p.store.save = async value => {
    await save(value);
    if (!edited && value.tasks.some(t => t.forkOrigin)) {
      edited = true; p.tasks = p.tasks.map(t => t.id === 'other' ? { ...t, draft: 'Typed during save' } : t);
    }
  };
  await p.send(); assert.equal(p.tasks.find(t => t.id === 'other').draft, 'Typed during save');
});


test('a deferred target save and later auto-save both retain the same fork identity before any RPC', async () => {
  const { p, events, manager, forks } = harness(); await p.forkAgent('agent-user-1');
  let release; const gate = new Promise(resolve => { release = resolve; });
  const queued = []; let durable; let first = true; let tail = Promise.resolve();
  p.store.save = value => {
    const snapshot = plain(value); queued.push(snapshot); const shouldWait = first; first = false;
    const operation = tail.then(async () => { if (shouldWait) await gate; durable = snapshot; });
    tail = operation; return operation;
  };
  const originalFork = manager.fork;
  manager.fork = async (...args) => {
    const target = args[3];
    assert.ok(durable.tasks.some(task => task.id === target.id), 'target must be durable before the first fork RPC');
    assert.equal(durable.tasks.find(task => task.id === 'source').forkDraft.targetTaskId, target.id);
    return originalFork(...args);
  };
  let backgroundSave; p.saveSoon = () => { backgroundSave = p.store.save(p.snapshot()); };
  const sending = p.send();
  assert.equal(forks.busy('source'), true); assert.equal(forks.busy('branch-1'), true);
  assert.equal(p.tasks.find(task => task.id === 'source').forkDraft.targetTaskId, 'branch-1');
  assert.ok(p.tasks.some(task => task.id === 'branch-1'));
  p.saveSoon();
  assert.equal(queued.length, 2);
  for (const snapshot of queued) {
    assert.ok(snapshot.tasks.some(task => task.id === 'branch-1'));
    assert.equal(snapshot.tasks.find(task => task.id === 'source').forkDraft.targetTaskId, 'branch-1');
  }
  assert.ok(!events.some(event => ['connect', 'fork', 'send'].includes(event[0])));
  release(); await sending; await backgroundSave;
  assert.equal(forks.busy('source'), false); assert.equal(forks.busy('branch-1'), false);
  assert.deepEqual(events.filter(event => event[0] === 'fork'), [['fork', 'branch-1', 'user-1']]);
  assert.deepEqual(events.filter(event => event[0] === 'send'), [['send', 'branch-1', 'Historical question']]);
});

test('target save failure rolls back only the unpublished identity without starting an RPC', async () => {
  const { p, events } = harness(); await p.forkAgent('agent-user-1');
  p.task().draft = 'Edited preview'; p.store.save = async () => { throw Error('disk full'); };
  await p.send();
  assert.equal(p.tasks.length, 1); assert.equal(p.selectedTaskId, 'source');
  assert.equal(p.task().draft, 'Edited preview'); assert.equal(p.task().forkDraft.targetTaskId, undefined);
  assert.ok(!events.some(event => ['connect', 'fork', 'send'].includes(event[0])));
  assert.equal(p.forkBusy, false);
});


test('a first-message branch with no inherited history stays discoverable after its first send fails', async () => {
  const { p } = harness('send'); await p.forkAgent('agent-user-1'); p.task().draft = 'Edited first question';
  await p.send(); const branch = p.task();
  // Forking at the first user entry inherits no prior messages; the idle remote snapshot is valid.
  branch.messages = []; branch.status = 'idle';
  assert.equal(branch.forkOrigin.contextReady, true); assert.equal(branch.draft, 'Edited first question');
  assert.equal(models.isTaskDraft(branch), false, 'a user-submitted branch must keep a sidebar row even with empty history');
  assert.equal(models.reusableProjectDraft(p.tasks, { id: 'project' },
    { id: branch.locationId, hostId: branch.hostId, directory: branch.directory }, branch.id), undefined,
    'a new-session shortcut must not silently reuse or replace the branch');
  p.selectedTaskId = 'source'; assert.ok(p.tasks.some(task => task.id === branch.id && !models.isTaskDraft(task)));
  p.selectedTaskId = branch.id; assert.equal(p.task().draft, 'Edited first question');
});

test('image fork restores vision attachments once and cancellation restores the original composer', async () => {
  const { p, original, events } = harness();
  const image = { path: '/remote/photo.png', mimeType: 'image/png' };
  original.messages[0].images = [image];
  original.messages[0].text = 'Describe the photo\n\nUploaded files (absolute paths on the current machine):\n' + JSON.stringify({ name: 'photo.png', path: image.path });
  await p.forkAgent('agent-user-1');
  assert.equal(p.task().draft, 'Describe the photo');
  assert.equal(p.task().attachments.length, 1); assert.equal(p.task().attachments[0].remotePath, image.path);
  assert.equal(p.task().attachments[0].mimeType, image.mimeType); assert.equal(p.task().attachments[0].status, 'ready');
  assert.equal(p.task().attachments[0].target, attachmentTarget(p.hosts[0], original.directory));
  assert.equal(original.attachments[0].id, 'original-file');
  await p.cancelForkPreview(); assert.equal(p.task().draft, 'Original draft');
  assert.equal(p.task().attachments[0].id, 'original-file');
  assert.ok(!events.some(event => event[0] === 'send' || event[0] === 'fork'));
});
