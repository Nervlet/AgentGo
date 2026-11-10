import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { model, source, plain, settleCommands, fixture, harness, agentViewFixture, uploadFixture, startedRecentFixture, sendSortFixture, orderedSidebarTasks } from '../helpers/workbench-harness.mjs';

test('successful explicit sends reorder only main session views; visits and background answers leave main and pins alone', async () => {
  const h = harness(true), state = h.open(sendSortFixture()), [a, b] = state.tasks, originalIds = state.tasks.map(task => task.id);
  h.index.selectTask(b); await h.index.send();
  assert.deepEqual(orderedSidebarTasks(h.index), [b.id, a.id]); assert.deepEqual(orderedSidebarTasks(h.index, 'pinned-task'), originalIds);
  assert.deepEqual(plain(h.index.tasks.map(task => task.id)), originalIds, 'sorting must not mutate the backing array');
  const workspaces = plain(h.index.workspaces), messages = h.index.tasks.find(task => task.id === b.id).messages;
  h.index.selectTask(a); assert.equal(h.index.recentTaskIds[0], a.id);
  assert.deepEqual(orderedSidebarTasks(h.index), [b.id, a.id]);
  h.index.onAgentView(agentViewFixture(a.id));
  assert.deepEqual(orderedSidebarTasks(h.index), [b.id, a.id]); assert.deepEqual(orderedSidebarTasks(h.index, 'pinned-task'), originalIds);
  assert.equal(h.index.tasks.find(task => task.id === b.id).messages, messages);
  assert.deepEqual(plain(h.index.workspaces), workspaces); assert.deepEqual(h.calls.closes, []);
  h.index.setDraft('Another explicit question'); await h.index.send();
  assert.deepEqual(orderedSidebarTasks(h.index), [a.id, b.id]); assert.deepEqual(orderedSidebarTasks(h.index, 'pinned-task'), originalIds);
});

test('concurrent sends use click order rather than reply arrival and a late acknowledgement preserves newer drafts/history', async () => {
  const h = harness(true), state = h.open(sendSortFixture()), [a, b] = state.tasks;
  let finishA; h.behavior.agentSend = async task => { if (task.id === a.id) await new Promise(resolve => { finishA = resolve; }); };
  const sendingA = h.index.send(); h.index.setDraft('Do not erase this newer draft');
  h.index.onAgentView(agentViewFixture(a.id));
  h.index.selectTask(b); await h.index.send(); const recent = plain(h.index.recentTaskIds);
  finishA(); await sendingA;
  assert.deepEqual(orderedSidebarTasks(h.index), [b.id, a.id]); assert.deepEqual(plain(h.index.recentTaskIds), recent);
  const currentA = h.index.tasks.find(task => task.id === a.id);
  assert.equal(currentA.lastSentOrder, 1); assert.equal(h.index.task().lastSentOrder, 2);
  assert.equal(currentA.draft, 'Do not erase this newer draft'); assert.equal(currentA.unreadReplyId, 'agent-reply');
  assert.equal(currentA.messages.at(-1).text, 'Answer A'); assert.equal(h.index.selectedTaskId, b.id);
});

test('failed and empty sends do not manufacture successful-send order, while attachment-only sends count', async () => {
  const h = harness(true), state = h.open(sendSortFixture()), [a, b] = state.tasks;
  a.lastSentOrder = 10; h.index.selectTask(b); h.behavior.agentSend = async () => { throw Error('offline'); };
  await h.index.send(); assert.deepEqual(orderedSidebarTasks(h.index), [a.id, b.id]);
  assert.equal(h.index.task().lastSentOrder, undefined); assert.equal(h.index.task().draft, b.draft);
  h.behavior.agentSend = async () => {}; h.index.setDraft(''); await h.index.send();
  assert.equal(h.index.task().lastSentOrder, undefined);
  h.index.updateTask({ ...h.index.task(), attachments: [{ id: 'file', status: 'ready', remotePath: '/tmp/file' }] });
  await h.index.send(); assert.ok(h.index.task().lastSentOrder > 10); assert.deepEqual(orderedSidebarTasks(h.index), [b.id, a.id]);
});

test('queued steering/follow-up messages update main order without changing this run start; global sends share the same sequence', async () => {
  const h = harness(true), state = h.open(sendSortFixture()), [a, b] = state.tasks;
  const active = agentViewFixture(a.id); active.snapshot.status = 'running'; active.snapshot.activeRunId = 'run';
  h.index.onAgentView(active); const began = h.index.task().agentRunStartedAt;
  h.agentManager.view = () => active;
  h.agentManager.enqueue = async () => {};
  await h.index.enqueueAgent('steer'); const firstOrder = h.index.task().lastSentOrder;
  assert.ok(firstOrder > 0); assert.equal(h.index.task().agentRunStartedAt, began);
  await h.index.enqueueAgent('followUp'); assert.ok(h.index.task().lastSentOrder > firstOrder);
  assert.equal(h.index.task().agentRunStartedAt, began);
  const global = { ...model.newGlobalTask(), draft: 'Phone work', messages: [{ id: 'u-global', role: 'user', text: 'Earlier', time: '' }] };
  h.index.tasks = h.index.tasks.concat([global]); h.index.selectTask(global); h.localManager.open(global); await h.index.send();
  assert.ok(h.index.task().lastSentOrder > h.index.tasks.find(task => task.id === a.id).lastSentOrder);
  assert.equal(h.calls.localSends.length, 1); assert.equal(h.index.tasks.find(task => task.id === b.id).lastSentOrder, undefined);
});

test('fold/settings/restart retain independent sorting and a restarted counter continues above all persisted send orders', async () => {
  const h = harness(true), state = h.open(sendSortFixture()), [a, b] = state.tasks;
  a.lastSentOrder = 41; h.index.selectTask(b); await h.index.send();
  assert.equal(h.index.task().lastSentOrder, 42);
  const before = plain(h.index.snapshot());
  for (const width of [320, 1000, 390, 900]) h.index.updateViewportWidth(width);
  h.index.openSettings(); h.index.exitSettings(); assert.deepEqual(plain(h.index.snapshot()), before);
  const restored = harness(true); restored.behavior.load = async () => before; await restored.index.restore();
  assert.deepEqual(orderedSidebarTasks(restored.index), [b.id, a.id]);
  assert.deepEqual(orderedSidebarTasks(restored.index, 'pinned-task'), [a.id, b.id]);
  restored.index.selectTask(restored.index.tasks.find(task => task.id === a.id)); await restored.index.send();
  assert.equal(restored.index.task().lastSentOrder, 43); assert.deepEqual(orderedSidebarTasks(restored.index), [a.id, b.id]);
  assert.deepEqual(h.calls.closes, []); assert.deepEqual(restored.calls.closes, []);
});

test('late successful sends cannot resurrect removed sessions, rank an archived task or cross a restore generation', async () => {
  for (const change of ['remove', 'archive', 'restore']) {
    const h = harness(true), state = h.open(sendSortFixture()), id = state.selectedTaskId;
    let finish; h.behavior.agentSend = async () => new Promise(resolve => { finish = resolve; });
    const sending = h.index.send(); await settleCommands();
    if (change === 'remove') h.index.tasks = h.index.tasks.filter(task => task.id !== id);
    if (change === 'archive') h.index.tasks.find(task => task.id === id).archived = true;
    if (change === 'restore') h.index.restoreGeneration++;
    const before = plain(h.index.tasks); finish(); await sending;
    assert.deepEqual(plain(h.index.tasks), before, change);
  }
});

test('a late created session stays saved while a newer session selection and project editor keep their state', async () => {
  for (const global of [false, true]) {
    const h = harness(), state = h.open();
    state.tasks.forEach(task => { task.messages = [{ id: 'earlier-user', role: 'user', text: 'Earlier', time: '' }]; });
    const create = h.application.management.createSession.bind(h.application.management);
    let finish, createdId;
    h.application.management.createSession = async (...args) => {
      const task = await create(...args); createdId = task.id;
      await new Promise(resolve => { finish = resolve; }); return task;
    };
    const pending = global ? h.index.createGlobalTask() : h.index.createTask(state.projects[0].id);
    await settleCommands(); assert.ok(finish); assert.ok(h.index.tasks.some(task => task.id === createdId));
    h.index.selectTask(h.index.tasks.find(task => task.id === state.tasks[1].id));
    h.index.openProject(state.projects[1]); h.index.projectDraft = { ...h.index.projectDraft, name: 'New editor draft' };
    finish(); await pending;
    assert.equal(h.index.selectedTaskId, state.tasks[1].id); assert.equal(h.index.projectPageOpen, true);
    assert.equal(h.index.projectDraft.name, 'New editor draft'); assert.ok(h.index.tasks.some(task => task.id === createdId));
  }
});

test('late session creation cannot navigate across restore or background and the latest creation intent wins', async () => {
  for (const invalidate of ['restore', 'background', 'newCreation']) {
    const h = harness(), state = h.open();
    state.tasks.forEach(task => { task.messages = [{ id: 'earlier-user', role: 'user', text: 'Earlier', time: '' }]; });
    const create = h.application.management.createSession.bind(h.application.management);
    let finish, createdId, first = true;
    h.application.management.createSession = async (...args) => {
      const task = await create(...args);
      if (first) { first = false; createdId = task.id; await new Promise(resolve => { finish = resolve; }); }
      return task;
    };
    const pending = h.index.createGlobalTask(); await settleCommands();
    if (invalidate === 'restore') h.index.restoreGeneration++;
    if (invalidate === 'background') h.index.workbenchForeground = false;
    if (invalidate === 'newCreation') await h.index.createTask(state.projects[1].id);
    const selected = h.index.selectedTaskId; finish(); await pending;
    assert.equal(h.index.selectedTaskId, selected, invalidate); assert.ok(h.index.tasks.some(task => task.id === createdId));
  }
});
