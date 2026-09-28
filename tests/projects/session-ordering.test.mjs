import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const activity = loadEts('entry/src/main/ets/core/workspace/SessionActivity.ets');
const nav = loadEts('entry/src/main/ets/features/projects/model/ProjectNavigation.ets', {
  '../../../core/workspace/WorkbenchModels': model, '../../../core/workspace/SessionActivity': activity
});
let now = Date.parse('2026-09-28T12:00:00Z');
class Clock extends Date { static now() { return now; } }
const { projectAgentConversation: project } = loadEts('entry/src/main/ets/core/workspace/AgentConversationProjection.ets', {
  './TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets')
}, { Date: Clock });
const ids = tasks => Array.from(tasks, task => task.id);
const plain = value => JSON.parse(JSON.stringify(value));
function fixture() {
  const host = { id: 'h', name: 'Host', hostname: 'host', username: 'dev', port: 22, authentication: 'password' };
  const folder = model.bindProjectLocation(model.newProject('Project'), host, '/repo');
  const tasks = Array.from({ length: 3 }, (_, i) => ({ ...model.newProjectTask(folder, folder.locations[0], host, 'Project ' + i),
    messages: [{ id: 'u' + i, role: 'user', text: 'Work', time: '' }], pinned: true, status: 'completed' }));
  tasks.push(...Array.from({ length: 3 }, (_, i) => ({ ...model.newGlobalTask(), title: 'Global ' + i,
    messages: [{ id: 'g' + i, role: 'user', text: 'Work', time: '' }], pinned: true, status: 'completed' })));
  return { hosts: [host], projects: [folder], tasks, navigation: { collapsedHostIds: [], collapsedProjectIds: [] } };
}
const rows = f => nav.sidebarNavigationRows(f.hosts, f.projects, f.tasks, f.navigation);
const taskIds = (rows, kind) => Array.from(rows).filter(row => row.kind === kind).map(row => row.task.id);

test('main project/global views sort by last explicit send, while legacy ties, pins and owning task references stay stable', () => {
  const f = fixture(), baseline = ids(f.tasks), legacy = plain(f);
  assert.deepEqual(taskIds(rows(f), 'task'), baseline); assert.deepEqual(plain(f), legacy);
  f.tasks[1].lastSentOrder = 20; f.tasks[2].lastSentOrder = 10;
  f.tasks[4].lastSentOrder = 40; f.tasks[5].lastSentOrder = 30;
  f.navigation.recentTaskIds = [f.tasks[0].id, f.tasks[5].id];
  const before = plain(f), result = rows(f);
  assert.deepEqual(taskIds(result, 'task'), [baseline[1], baseline[2], baseline[0], baseline[4], baseline[5], baseline[3]]);
  assert.deepEqual(taskIds(result, 'pinned-task'), baseline);
  assert.deepEqual(taskIds(result, 'recent-task'), [baseline[0], baseline[5]]);
  assert.deepEqual(plain(f), before); assert.deepEqual(ids(f.tasks), baseline);
  for (const row of result.filter(row => row.task)) assert.equal(row.task, f.tasks.find(task => task.id === row.task.id));
  f.tasks[2].lastSentOrder = 20; assert.deepEqual(ids(nav.sentSessionOrder(f.tasks.slice(0, 3))), [baseline[1], baseline[2], baseline[0]]);
});

test('visits, replies, titles, unread counters and disclosure do not change main or pinned ordering', () => {
  const f = fixture(); f.tasks[2].lastSentOrder = 9; f.tasks[5].lastSentOrder = 8;
  const before = taskIds(rows(f), 'task'), pins = taskIds(rows(f), 'pinned-task');
  f.navigation.recentTaskIds = ids(f.tasks).reverse();
  f.tasks[0].messages.push({ id: 'answer', role: 'assistant', text: 'Finished', time: '' });
  f.tasks[0].unreadReplyId = 'answer'; f.tasks[0].title = 'Renamed by agent';
  assert.deepEqual(taskIds(rows(f), 'task'), before); assert.deepEqual(taskIds(rows(f), 'pinned-task'), pins);
  f.navigation.remoteCollapsed = true; f.navigation.globalCollapsed = true; rows(f);
  f.navigation.remoteCollapsed = false; f.navigation.globalCollapsed = false;
  assert.deepEqual(taskIds(rows(f), 'task'), before);
});

test('attention precedes runs, then newest starts first; equal/unknown starts retain old order without sorting the source', () => {
  const f = fixture(), baseline = ids(f.tasks);
  const states = ['running', 'attention', 'syncing', 'preparing', 'attention', 'paused'];
  const entries = f.tasks.map((task, i) => ({ taskId: task.id, state: states[i], startedAt: [200, 100, 500, 300, 400, 200][i] }));
  const active = () => taskIds(nav.activeSessionRows(f.hosts, f.projects, f.tasks, entries), 'active-task');
  assert.deepEqual(active(), [baseline[4], baseline[1], baseline[2], baseline[3], baseline[0], baseline[5]]);
  f.tasks[0].lastSentOrder = 1000; f.navigation.recentTaskIds = [baseline[0]];
  assert.deepEqual(active(), [baseline[4], baseline[1], baseline[2], baseline[3], baseline[0], baseline[5]]);
  entries[1].state = 'running'; assert.deepEqual(active(), [baseline[4], baseline[2], baseline[3], baseline[0], baseline[5], baseline[1]]);
  entries[2].state = 'idle'; assert.deepEqual(active(), [baseline[4], baseline[3], baseline[0], baseline[5], baseline[1]]);
  assert.deepEqual(ids(f.tasks), baseline);
});

function snapshot(runId = 'run-1', time = '2026-09-28T10:00:00Z') {
  return { sessionId: 'session', status: 'running', activeRunId: runId, latestSeq: 1, updatedAt: time,
    messages: [{ id: 'user-' + runId, role: 'user', runId, text: 'Work', createdAt: time }] };
}
const view = snapshot => ({ taskId: 'session', connected: true, busy: false, error: '', sshState: { phase: 'ready' }, snapshot });

test('run start persists through output, replay and disconnect; a new run changes its own start but never the explicit-send order', () => {
  const source = { ...fixture().tasks[0], id: 'session', lastSentOrder: 12 };
  const first = snapshot(); const live = project(source, first), start = Date.parse(first.messages[0].createdAt);
  assert.equal(live.agentRunStartedAt, start); assert.equal(live.lastSentOrder, 12);
  let entries = activity.updateSessionActivity([], live, view(first), start + 100);
  const streamed = { ...first, latestSeq: 99, updatedAt: '2026-09-28T11:00:00Z', messages: first.messages.concat({
    id: 'answer', role: 'assistant', runId: 'run-1', text: 'Token', createdAt: '2026-09-28T10:01:00Z', status: 'streaming' }) };
  const changed = project(live, streamed); assert.equal(changed.agentRunStartedAt, start); assert.equal(changed.lastSentOrder, 12);
  assert.equal(activity.updateSessionActivity(entries, changed, view(streamed), start + 10000), entries);
  entries = activity.updateSessionActivity(entries, changed, { ...view(streamed), connected: false }, start + 20000);
  assert.equal(entries[0].startedAt, start);
  entries = activity.updateSessionActivity(entries, changed, { ...view(streamed), snapshot: undefined, connected: false }, start + 30000);
  assert.equal(entries[0].startedAt, start);
  const restarted = activity.updateSessionActivity([], changed, { ...view(streamed), snapshot: undefined, connected: false }, start + 40000);
  assert.equal(restarted[0].startedAt, start);
  const second = snapshot('run-2', '2026-09-28T11:00:00Z'), next = project(changed, second);
  assert.ok(next.agentRunStartedAt > start); assert.equal(next.lastSentOrder, 12);
  const newEntries = activity.updateSessionActivity(entries, next, view(second), start + 50000);
  assert.equal(newEntries[0].startedAt, next.agentRunStartedAt); assert.equal(newEntries[0].runId, 'run-2');
});

test('provisional idle snapshots during resync keep the unresolved run and its position until synchronization really finishes', () => {
  const source = { ...fixture().tasks[0], id: 'session' }, first = snapshot();
  const running = project(source, first), entries = activity.updateSessionActivity([], running, view(first));
  const interim = { ...first, status: 'idle', activeRunId: null }, projected = project(running, interim);
  const syncing = activity.updateSessionActivity(entries, projected, { ...view(interim), synchronizing: true });
  assert.equal(syncing[0].state, 'syncing'); assert.equal(syncing[0].startedAt, running.agentRunStartedAt);
  assert.equal(activity.updateSessionActivity(syncing, projected, { ...view(interim), synchronizing: true }), syncing);
  const interrupted = activity.updateSessionActivity(syncing, projected, { ...view(interim), connected: false });
  assert.equal(interrupted[0].state, 'syncing'); assert.equal(interrupted[0].startedAt, running.agentRunStartedAt);
  const confirmed = activity.updateSessionActivity(interrupted, projected, view(interim));
  assert.equal(confirmed[0].state, 'idle'); assert.equal(confirmed[0].startedAt, undefined);
});

test('local automatic resume retains the original turn start instead of looking like a newly sent message', () => {
  const source = { ...model.newGlobalTask(), id: 'session', lastSentOrder: 10 }, first = snapshot();
  const running = project(source, first), paused = project(running, { ...first, status: 'interrupted', activeRunId: null });
  const pausedEntry = activity.updateSessionActivity([], paused, { ...view({ ...first, status: 'interrupted', activeRunId: null }), paused: true }, now);
  assert.equal(pausedEntry[0].startedAt, running.agentRunStartedAt);
  const resumeSnapshot = { ...first, activeRunId: 'resumed-run', updatedAt: '2026-09-28T13:00:00Z' };
  const resumed = project(paused, resumeSnapshot);
  assert.equal(resumed.agentRunStartedAt, running.agentRunStartedAt); assert.equal(resumed.lastSentOrder, 10);
  assert.equal(activity.updateSessionActivity(pausedEntry, resumed, view(resumeSnapshot), now)[0].startedAt, running.agentRunStartedAt);
});

test('message-less runs use one observation time, not changing updatedAt, and unknown legacy work is not promoted on reconnect', () => {
  const source = { ...fixture().tasks[0], id: 'session' }, first = { ...snapshot(), messages: [] };
  const initial = project(source, first); assert.equal(initial.agentRunStartedAt, now);
  now += 60000; assert.equal(project(initial, { ...first, updatedAt: new Date(now).toISOString() }), initial);
  const unknown = { ...source, status: 'running', agentRunId: 'old-run' };
  const entry = activity.updateSessionActivity([], unknown, { ...view(undefined), connected: false }, now);
  assert.equal(entry[0].startedAt, undefined);
  const preparing = activity.updateSessionActivity([], source, { ...view(undefined), busy: true, connected: false }, now);
  assert.equal(preparing[0].startedAt, now);
  assert.equal(activity.updateSessionActivity(preparing, source, { ...view(undefined), busy: true, connected: false }, now + 10000), preparing);
});
