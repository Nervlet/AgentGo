import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const models = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const management = loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': models });
const attachments = loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets');
const plain = value => JSON.parse(JSON.stringify(value));
const attachment = id => ({ id, name: id + '.txt', size: 1, transferred: 1, status: 'ready', remotePath: '/tmp/' + id, target: 'host', error: '' });

function harness({ saved, failure, local = false } = {}) {
  const events = [], saves = [], enabled = new Set();
  const host = { id: 'host', hostname: 'machine', port: 22, username: 'user' };
  const location = { id: 'location', hostId: 'host', directory: '/workspace' };
  const project = { id: 'project', locations: [location] };
  const historical = { id: 'agent-user-1', piEntryId: 'historical', role: 'user', text: 'Historical question' };
  const original = { id: 'source', scope: local ? 'global' : 'project', title: 'Original', projectId: project.id, hostId: host.id,
    locationId: location.id, directory: location.directory, draft: 'Original draft', status: 'completed',
    attachments: local ? [] : [attachment('original-file')], messages: [historical] };
  const view = { capabilities: local ? ['session.edit'] : ['session.fork', 'session.edit'], connected: true, busy: false };
  const manager = { isEnabled: id => enabled.has(id), view: () => view,
    async connect(task) { events.push(['connect', task.id]); },
    async fork(source, selectedHost, anchor, target) {
      assert.equal(source.id, original.id); assert.equal(selectedHost.id, host.id);
      events.push(['fork', target.id, anchor]);
      if (failure === 'reject') throw Error('anchor rejected');
      enabled.add(target.id);
      if (failure === 'lost') throw Error('lost ACK');
      return historical.text;
    },
    async send(task, ...args) { events.push(['send', task.id, args.at(-1)]); },
    acknowledgeForkDraft: id => events.push(['ack', id]) };
  const { ApplicationForks } = loadEts('entry/src/main/ets/core/application/ApplicationForks.ets', {
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID } },
    '../agent/AgentRuntime': { AgentRuntime: { manager: () => manager } },
    '../agent/local/LocalAgentRuntime': { LocalAgentRuntime: { manager: () => manager } },
    '../workspace/WorkbenchModels': { ...models, newProjectTask: (_project, _location, _host, title) => ({
      id: 'branch-1', scope: 'project', title, hostId: host.id, directory: location.directory,
      locationId: location.id, projectId: project.id, draft: '', status: 'idle', messages: [] }) },
    '../workspace/WorkbenchManagement': management, '../workspace/TaskAttachment': attachments,
    '../workspace/SessionDeletion': { sessionDeletionPending: (_id, task) => !!task?.deletion }
  });
  const state = { ...models.emptyWorkbench(), hosts: [host], projects: [project], tasks: saved?.tasks ?? [original], selectedTaskId: 'source' };
  const context = { snapshot: () => ({ ...state }), ready: () => true, beforeInput: () => {},
    send: async (task, operation) => { events.push(['order', task.id]); await operation(); },
    commit: async (_base, next) => { state.tasks = next.tasks; saves.push(plain(state)); },
    removeAttachment: async id => events.push(['remove', id]), selectSession: id => { state.selectedTaskId = id; } };
  return { state, events, saves, enabled, historical, original, view, manager, context, forks: new ApplicationForks(context),
    task: id => state.tasks.find(task => task.id === id) };
}

test('running source is never staged or blocked; the fork opens a separate unsent draft after committing its ID', async () => {
  const h = harness();
  h.original.status = 'running'; h.view.busy = true;
  h.view.snapshot = { activeRunId: 'active', queue: [{ requestId: 'queued' }], messages: [] };
  const queue = plain(h.view.snapshot.queue), before = plain(h.original);
  const fork = h.manager.fork;
  h.manager.fork = async (...args) => {
    assert.equal(h.saves[0].tasks[0].id, 'branch-1');
    assert.equal(h.saves[0].tasks[0].forkOrigin.contextReady, false);
    assert.deepEqual(h.saves[0].tasks[1], before);
    assert.equal(h.forks.busy('source'), false); assert.equal(h.forks.busy('branch-1'), true);
    await assert.rejects(h.forks.preview('source', 'user-1'));
    // Source changes while the file copy/ACK is pending, like a stream or typing in its composer.
    h.state.tasks = h.state.tasks.map(task => task.id === 'source' ? { ...task, draft: 'New source input' } : task);
    return fork(...args);
  };
  const result = JSON.parse(await h.forks.execute('prepare_session_fork', { sessionId: 'source', messageId: 'user-1' }, 'assistant'));
  assert.equal(result.sessionId, 'branch-1'); assert.equal(result.sourceSessionId, 'source');
  assert.equal(result.requiresInteraction, true); assert.equal(result.sent, false);
  assert.equal(h.state.selectedTaskId, 'branch-1');
  assert.equal(h.task('branch-1').draft, 'Historical question');
  assert.equal(h.task('branch-1').titleSource, 'fallback');
  assert.deepEqual(plain(h.task('branch-1').forkOrigin), { sourceTaskId: 'source', messageId: 'pi-historical', contextReady: true });
  assert.equal(models.isTaskDraft(h.task('branch-1')), false);
  assert.deepEqual(plain(h.task('source')), { ...before, draft: 'New source input' });
  assert.deepEqual(h.view.snapshot.queue, queue);
  assert.deepEqual(h.events, [['fork', 'branch-1', 'pi-historical'], ['ack', 'branch-1']]);
});

test('forking requires a native anchor, capability and project session', async () => {
  const h = harness();
  h.historical.piEntryId = undefined;
  await assert.rejects(h.forks.preview('source', 'user-1'));
  h.historical.piEntryId = 'historical';
  h.original.workspace = { state: 'active' };
  await assert.rejects(h.forks.preview('source', 'user-1'));
  h.original.workspace = undefined; h.view.connected = false;
  await assert.rejects(h.forks.preview('source', 'user-1'));
  await assert.rejects(h.forks.execute('prepare_session_fork', { sessionId: 'source', messageId: 'user-1' }, 'source'), /自身/);
  const local = harness({ local: true });
  await assert.rejects(local.forks.preview('source', 'user-1'));
  assert.deepEqual(h.events, []); assert.deepEqual(h.saves, []);
});

test('a tool-loaded anchor outside the UI projection and full Pi draft are usable', async () => {
  const h = harness(); h.view.snapshot = { messages: [{ id: 'older-message', piEntryId: 'older-entry', role: 'user',
    text: 'Clipped display row', createdAt: '2026-10-07' }] };
  const result = await h.forks.preview('source', 'older-message');
  assert.deepEqual(h.events[0], ['fork', result, 'pi-older-entry']);
  assert.equal(h.task(result).draft, 'Historical question');
});

test('a failed save or rejected anchor never leaves an empty target or changes the source', async () => {
  for (const failure of ['save', 'reject']) {
    const h = harness({ failure });
    if (failure === 'save') h.context.commit = async () => { throw Error('disk full'); };
    await assert.rejects(h.forks.preview('source', 'user-1'), failure === 'save' ? /disk full/ : /rejected/);
    assert.deepEqual(plain(h.state.tasks), [plain(h.original)]);
    assert.equal(h.forks.busy('branch-1'), false);
    assert.deepEqual(h.events, failure === 'save' ? [] : [['fork', 'branch-1', 'pi-historical']]);
  }
});

test('a lost reply retains one target for reconnect and never sends automatically', async () => {
  const h = harness({ failure: 'lost' });
  await assert.rejects(h.forks.preview('source', 'user-1'), /lost ACK/);
  assert.equal(h.task('branch-1').forkOrigin.contextReady, false);
  assert.equal(h.task('branch-1').draft, 'Historical question');
  assert.equal(h.task('source'), h.original);
  await h.forks.prepareTarget('branch-1');
  assert.equal(h.task('branch-1').forkOrigin.contextReady, true);
  assert.deepEqual(h.events, [['fork', 'branch-1', 'pi-historical'], ['connect', 'branch-1']]);
});

test('restart before the first RPC reuses the persisted target and native anchor even with no loaded source page', async () => {
  const h = harness(); await h.forks.preview('source', 'user-1');
  const reopened = harness({ saved: h.saves[0] });
  reopened.task('source').messages = []; reopened.view.connected = false;
  await reopened.forks.prepareTarget('branch-1');
  assert.equal(reopened.task('branch-1').forkOrigin.contextReady, true);
  assert.deepEqual(reopened.events, [['connect', 'source'], ['fork', 'branch-1', 'pi-historical']]);
});

test('image fork restores image inputs only in the target', async () => {
  const h = harness(); const image = { path: '/remote/photo.png', mimeType: 'image/png' };
  h.historical.images = [image];
  h.historical.text = 'Describe the photo\n\nUploaded files (absolute paths on the current machine):\n' +
    JSON.stringify({ name: 'photo.png', path: image.path });
  const id = await h.forks.preview('source', 'user-1'), target = h.task(id);
  assert.equal(target.draft, 'Describe the photo');
  assert.equal(target.attachments.length, 1); assert.equal(target.attachments[0].remotePath, image.path);
  assert.equal(target.attachments[0].mimeType, image.mimeType); assert.equal(target.attachments[0].status, 'ready');
  assert.equal(h.task('source').attachments[0].id, 'original-file');
});

for (const local of [false, true]) test(`in-place edit remains idle-only in ${local ? 'local' : 'remote'} chat`, async () => {
  const h = harness({ local });
  h.view.snapshot = { activeRunId: 'live', messages: [] };
  await assert.rejects(h.forks.preview('source', 'user-1', true), /编辑/);
  h.view.snapshot.activeRunId = null;
  assert.equal(await h.forks.preview('source', 'user-1', true), 'source');
  assert.equal(h.task('source').draft, 'Historical question');
  assert.equal(h.task('source').forkDraft.originalDraft, 'Original draft');
  assert.equal(h.state.tasks.length, 1); assert.deepEqual(h.events, []);
  h.view.snapshot.activeRunId = 'new-run';
  await assert.rejects(h.forks.sendEdited('source'), /编辑/);
  assert.deepEqual(h.events, []);
  h.view.snapshot.activeRunId = null;
  h.view.pendingOperation = true; // An idle retry may reconcile an existing edit outbox.
  await h.forks.sendEdited('source');
  assert.deepEqual(h.events, [['order', 'source'], ['send', 'source', 'historical']]);
  if (!local) h.task('source').attachments = [attachment('edit-file')];
  await h.forks.cancelPreview('source');
  assert.equal(h.task('source').draft, 'Original draft'); assert.equal(h.task('source').forkDraft, undefined);
  if (!local) {
    assert.equal(h.task('source').attachments[0].id, 'original-file');
    assert.deepEqual(h.events.at(-1), ['remove', 'edit-file']);
  }
});
