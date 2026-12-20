import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const attachments = loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets');
const management = loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': model, './TaskAttachment': attachments });
const { ApplicationWorkbench } = loadEts('entry/src/main/ets/core/application/ApplicationWorkbench.ets', { '../workspace/WorkbenchModels': model });
const { ApplicationManagement } = loadEts('entry/src/main/ets/core/application/ApplicationManagement.ets', {
  '../workspace/WorkbenchModels': model, '../workspace/WorkbenchManagement': management,
  '../workspace/Onboarding': loadEts('entry/src/main/ets/core/workspace/Onboarding.ets', { './WorkbenchModels': model }),
  '../workspace/TerminalHandoff': loadEts('entry/src/main/ets/core/workspace/TerminalHandoff.ets', { './WorkbenchModels': model })
});
const host = { id: 'host-1', name: 'Server', hostname: 'server', port: 22, username: 'user', authentication: 'privateKey' };
const remoteTask = () => ({ ...model.newGlobalTask(), id: 'remote-task', scope: 'project', hostId: host.id,
  projectId: 'project-1', directory: '/repo', messages: [], status: 'idle', draft: 'unsent input' });
const globalTask = () => ({ ...model.newGlobalTask(), id: 'global-task', draft: 'phone draft' });
const copy = value => JSON.parse(JSON.stringify(value));

function sessionsHarness() {
  const task = remoteTask(), local = globalTask();
  const state = { ...model.emptyWorkbench(), hosts: [host], tasks: [task, local] };
  const views = new Map();
  const snapshot = { sessionId: task.id, status: 'interrupted', messages: [{ id: 'm1', piEntryId: 'entry-1', role: 'user',
    text: 'original message', runId: 'run-1', createdAt: 'today' }], history: { before: 'older', revision: 'rev-1' } };
  views.set(task.id, { busy: false, connected: true, capabilities: ['session.edit', 'runs.recover'], queue: [], snapshot });
  views.set(local.id, { busy: false, connected: true, capabilities: ['session.edit', 'runs.recover'], queue: [], snapshot: { ...snapshot, sessionId: local.id } });
  const calls = [];
  const listeners = new Set();
  const runtime = { view: id => views.get(id), open: task => views.get(task.id), connect: async task => calls.push(['connect', task.id]),
    subscribe: listener => listeners.add(listener), unsubscribe: listener => listeners.delete(listener),
    loadHistory: async (...args) => calls.push(['history', ...args]), readNavigation: async () => ({ revision: 'rev-1', total: 2,
      anchors: [{ piEntryId: 'entry-1', text: 'one' }, { piEntryId: 'entry-2', text: 'two' }] }),
    readDetail: async (...args) => { calls.push(['detail', ...args]); return { text: 'complete output', nextOffset: 15, hasMore: false }; },
    enqueue: async (...args) => calls.push(['enqueue', ...args]), cancelQueued: async (...args) => calls.push(['cancel', ...args]),
    compact: async (...args) => calls.push(['compact', ...args]), continueTask: async (...args) => calls.push(['continue', ...args]),
    send: async (...args) => calls.push(['send', ...args]) };
  const { ApplicationSessions } = loadEts('entry/src/main/ets/core/application/ApplicationSessions.ets', {
    '@kit.ArkTS': { util: { generateRandomUUID: () => '00000000-0000-0000-0000-000000000000' } },
    '../agent/AgentRuntime': { AgentRuntime: { manager: () => runtime } },
    '../agent/local/LocalAgentRuntime': { LocalAgentRuntime: { manager: () => runtime } },
    '../workspace/WorkbenchModels': model, '../workspace/TaskAttachment': attachments,
    '../workspace/WorkbenchManagement': management,
    '../workspace/SessionDeletion': { sessionDeletionPending: (_id, task) => !!task?.deletion }
  });
  const context = { snapshot: () => state, ready: () => true, beforeInput: () => {}, send: async (_task, operation) => operation() };
  return { service: new ApplicationSessions(context), context, state, calls, views, runtime, listeners };
}

test('title preparation connects only its target and shares an existing connection without moving the UI', async () => {
  const { service, state, runtime, views, listeners, calls } = sessionsHarness();
  const [target, selected] = state.tasks;
  state.selectedTaskId = selected.id;
  state.hosts = [{ ...host, credentialId: 'saved-key' }];
  const before = copy(state);
  const view = views.get(target.id);
  view.connected = false;
  runtime.connect = async (task, machine) => {
    calls.push([task.id, machine.id]);
    view.connected = true;
  };
  assert.equal(await service.prepareTitle(target.id), view);
  assert.equal(await service.prepareTitle(target.id), view);
  assert.deepEqual(calls, [[target.id, host.id]]);
  assert.equal(listeners.size, 0);
  assert.deepEqual(copy(state), before);
});

test('title preparation requires explicit SSH verification and never operates on an archived or deleting chat', async () => {
  const { service, state, views, runtime, listeners, calls } = sessionsHarness();
  const task = state.tasks[0];
  const view = views.get(task.id);
  view.connected = false;
  await assert.rejects(service.prepareTitle(task.id), error => error.phase === 'auth');
  task.archived = true;
  await assert.rejects(service.prepareTitle(task.id), /归档/);
  task.archived = false;
  task.deletion = { stage: 'remote_pending' };
  await assert.rejects(service.prepareTitle(task.id), /删除/);
  delete task.deletion;
  assert.equal(calls.length, 0);
  state.hosts = [{ ...host, credentialId: 'saved-key' }];
  runtime.connect = async () => {
    for (const listener of listeners) listener({ taskId: task.id, sshState: { phase: 'verify', requiresInteraction: true } });
    return new Promise(() => {});
  };
  await assert.rejects(service.prepareTitle(task.id), error => error.phase === 'verify');
  assert.equal(listeners.size, 0);
});

test('SSH native trust returns an explicit interaction result without holding CodeMode indefinitely', async () => {
  const { service, runtime, listeners, views } = sessionsHarness();
  views.get('remote-task').connected = false;
  const current = views.get('remote-task');
  runtime.connect = async () => {
    for (const listener of listeners) listener({ ...current, taskId: 'remote-task', sshState: { phase: 'verify', requiresInteraction: true } });
    return new Promise(() => {});
  };
  // Saved credentials still cannot silently approve an unknown host fingerprint.
  host.credentialId = 'saved-key';
  try {
    const result = JSON.parse(await service.execute('read_session_history', { sessionId: 'remote-task' }, 'global-task'));
    assert.equal(result.requiresInteraction, true); assert.equal(result.applied, false); assert.equal(result.phase, 'verify');
    assert.equal(listeners.size, 0);
  } finally { delete host.credentialId; }
});

test('history returns stable message positions and bounded summaries without inline image payloads', async () => {
  const { service, views, calls } = sessionsHarness();
  const image = 'X'.repeat(500000);
  views.get('remote-task').snapshot.messages[0].content = [{ type: 'image', detailRef: 'image-ref', data: image, mimeType: 'image/png' },
    { type: 'toolCall', toolName: 'browser', output: 'A'.repeat(6000), detailRef: 'tool-ref' }];
  const result = JSON.parse(await service.execute('read_session_history', { sessionId: 'remote-task', direction: 'around', entryId: 'entry-1' }));
  assert.equal(result.messages[0].piEntryId, 'entry-1');
  assert.equal(result.messages[0].content[0].detailRef, 'image-ref');
  assert.equal(result.messages[0].content[0].data, undefined);
  assert.equal(result.messages[0].content[1].output.length, 2000);
  assert.ok(calls.some(call => call[0] === 'history' && call[2] === 'around' && call[3] === 'entry-1'));
  const reads = calls.filter(call => call[0] === 'history').length;
  await service.execute('read_session_history', { sessionId: 'remote-task', direction: 'current', offset: 0, limit: 1 });
  assert.equal(calls.filter(call => call[0] === 'history').length, reads, 'pagination of the loaded window must not shift it by fetching another page');
  await assert.rejects(service.execute('read_session_navigation', { sessionId: 'global-task', expectedRevision: 'old' }), /历史已变化/);
  assert.equal(JSON.parse(await service.execute('read_session_navigation', { sessionId: 'global-task', offset: 1, limit: 1 })).anchors[0].piEntryId, 'entry-2');
});

test('UI and CodeMode share queue operations while preserving the user input and self-operation guard', async () => {
  const { service, state, calls, context } = sessionsHarness();
  await service.enqueue({ ...state.tasks[0], draft: 'UI prompt' }, 'steer');
  await service.execute('enqueue_session_message', { sessionId: 'remote-task', prompt: 'Agent prompt', queueMode: 'followUp' }, 'global-task');
  assert.deepEqual(calls.filter(call => call[0] === 'enqueue').map(call => [call[1].draft, call[3]]), [['UI prompt', 'steer'], ['Agent prompt', 'followUp']]);
  assert.equal(state.tasks[0].draft, 'unsent input');
  await assert.rejects(service.execute('continue_session', { sessionId: 'global-task' }, 'global-task'), /自身/);
  await assert.rejects(service.execute('compact_session', { sessionId: 'global-task' }), /不支持/);
  context.beforeInput = () => { throw Error('Upload still in progress'); };
  await assert.rejects(service.execute('enqueue_session_message', { sessionId: 'remote-task', prompt: 'blocked' }), /Upload/);
});

test('the shared send-order adapter captures queue, continue and retry intent before connection work awaits', async t => {
  for (const operation of ['enqueue_session_message', 'continue_session', 'retry_session']) await t.test(operation, async () => {
    const { service, calls, context } = sessionsHarness();
    context.send = async (request, execute) => { calls.push(['captureOrder', request.id]); await execute(); };
    await service.execute(operation, { sessionId: 'remote-task', prompt: 'queued followup', queueMode: 'followUp' }, 'global-task');
    const capture = calls.findIndex(call => call[0] === 'captureOrder'), connect = calls.findIndex(call => call[0] === 'connect');
    assert.ok(capture >= 0, 'the UI and Agent path must use the shared successful-send adapter');
    assert.ok(capture < connect, 'connection latency must not reorder explicit user actions');
    assert.equal(calls.filter(call => call[0] === 'captureOrder').length, 1);
  });
});

test('retry persists successful-send order even when the current composer is empty', async () => {
  const { service, state, context, calls } = sessionsHarness(); state.tasks[0].draft = ''; state.tasks[0].attachments = [];
  const workbench = new ApplicationWorkbench({ load: async () => copy(state), save: async () => {} }); await workbench.load();
  const management = new ApplicationManagement({ snapshot: () => workbench.snapshot(), commit: (base, next) => workbench.commit(base, next),
    ready: () => workbench.isReady(), deleteSessions: async () => {} });
  context.snapshot = () => workbench.snapshot(); context.send = (request, execute) => management.sendAndRemember(request, execute, true);
  await service.execute('retry_session', { sessionId: 'remote-task' }, 'global-task');
  assert.ok(workbench.snapshot().tasks[0].lastSentOrder > 0, 'retry must participate in the same persisted session order as other sends');
  assert.equal(workbench.durableSnapshot().tasks[0].lastSentOrder, workbench.snapshot().tasks[0].lastSentOrder);
  assert.equal(calls.find(call => call[0] === 'continue')[1].draft, '');
  assert.equal(workbench.snapshot().tasks[0].draft, '');
});

test('shared submission sends global and remote prompts while retaining the Agent caller\'s current composer', async t => {
  for (const sessionId of ['global-task', 'remote-task']) await t.test(sessionId, async () => {
    const { service, state, calls, context } = sessionsHarness();
    const current = state.tasks.find(task => task.id === sessionId), draft = current.draft;
    current.attachments = [{ id: 'unsent-file', name: 'keep.png', status: 'ready', remotePath: '/repo/keep.png' }];
    context.send = async (request, execute) => { calls.push(['captureOrder', request.draft]); await execute(); };
    await service.execute('submit_session_message', { sessionId, prompt: 'Agent requested prompt' }, 'another-task');
    const send = calls.find(call => call[0] === 'send');
    assert.equal(send[1].draft, 'Agent requested prompt'); assert.equal(send[1].attachments.length, 0);
    if (sessionId === 'global-task') assert.equal(send[2], true);
    else { assert.equal(send[2].id, host.id); assert.equal(send[3], true); }
    assert.equal(current.draft, draft); assert.equal(current.attachments[0].id, 'unsent-file');
    assert.equal(calls.filter(call => call[0] === 'captureOrder').length, 1);
    const connect = calls.findIndex(call => call[0] === 'connect');
    if (connect >= 0) assert.ok(calls.findIndex(call => call[0] === 'captureOrder') < connect);
  });
});

test('native submission uses the current input and normal runtime composer handling on both scopes', async t => {
  for (const sessionId of ['global-task', 'remote-task']) await t.test(sessionId, async () => {
    const { service, state, calls } = sessionsHarness(), current = state.tasks.find(task => task.id === sessionId);
    await service.submit(current);
    const send = calls.find(call => call[0] === 'send');
    assert.equal(send[1].draft, current.draft);
    assert.equal(sessionId === 'global-task' ? send[2] : send[3], false);
  });
});

test('both submission adapters reject self-operations and native input guards before opening a runtime', async () => {
  const { service, state, calls, context } = sessionsHarness();
  await assert.rejects(service.execute('submit_session_message', { sessionId: 'global-task', prompt: 'unsafe self submit' }, 'global-task'), /自身/);
  context.beforeInput = () => { throw Error('Attachment upload still in progress'); };
  await assert.rejects(service.submit(state.tasks[0]), /Attachment upload/);
  await assert.rejects(service.execute('submit_session_message', { sessionId: 'remote-task', prompt: 'blocked' }, 'global-task'), /Attachment upload/);
  assert.equal(calls.some(call => call[0] === 'connect' || call[0] === 'send'), false);
});

test('retry recovers the failed request without overwriting an unrelated draft', async () => {
  const { service, state, calls, views } = sessionsHarness();
  views.get('remote-task').snapshot.messages[0].images = [{ path: '/repo/image.png', mimeType: 'image/png' }];
  await service.execute('retry_session', { sessionId: 'remote-task' }, 'global-task');
  const continued = calls.find(call => call[0] === 'continue');
  assert.equal(continued[1].draft, 'unsent input'); assert.equal(continued[3], 'retry');
  assert.equal(calls.some(call => call[0] === 'send'), false);
  assert.equal(state.tasks[0].draft, 'unsent input');
  views.get('remote-task').snapshot.history.after = 'newer';
  await assert.rejects(service.retry('remote-task'), /最新历史/);
});

function workspaceHarness() {
  let state = { ...model.emptyWorkbench(), hosts: [host], tasks: [remoteTask()], workspaces: [model.newWorkspace(host.id, '/repo')] };
  const calls = [], phases = new Map(), rules = new Map(), agentViews = new Map();
  let failCommit = false;
  const terminals = { state: id => phases.get(id) ?? { phase: 'idle', message: 'idle', generation: 0 },
    connect: async id => { calls.push(['connect', id]); phases.set(id, { phase: 'verify', message: 'verify host', generation: 1 }); },
    close: id => calls.push(['close', id]), disconnect: id => calls.push(['disconnect', id]), history: () => ['hello', ' world'],
    write: (...args) => { calls.push(['write', ...args]); return true; } };
  const forwards = { list: () => Array.from(rules.values()).map(rule => ({ rule, state: { phase: 'idle' } })),
    save: rule => { rules.set(rule.id, copy(rule)); calls.push(['save', rule.id]); }, remove: id => rules.delete(id),
    start: async id => calls.push(['start', id]), stop: id => calls.push(['stop', id]) };
  const { ApplicationWorkspace } = loadEts('entry/src/main/ets/core/application/ApplicationWorkspace.ets', {
    '../forwarding/PortForwardRuntime': { PortForwardRuntime: { manager: () => forwards } },
    '../workspace/TerminalRuntime': { TerminalRuntime: { manager: () => terminals, read: () => terminals.history().join(''), connect: (...args) => terminals.connect(...args) } },
    '../agent/local/LocalAgentRuntime': { LocalAgentRuntime: { manager: () => ({view: id => agentViews.get(id) ?? {busy: false}}) } },
    '../agent/AgentRuntime': { AgentRuntime: { manager: () => ({ view: id => agentViews.get(id) ?? { busy: false } }) } },
    '../workspace/WorkbenchModels': model, '../workspace/SessionDeletion': { sessionDeletionPending: (_id, task) => !!task?.deletion }
  });
  const context = { snapshot: () => copy(state), ready: () => true,
    beforeInput: () => {},
    files: location => ({ context: async () => ({ directory: location.directory,
      repositoryRoot: location.directory.startsWith('/repo') || location.directory === '/alias' ? '/repo' : location.directory, branch: 'main' }),
      connectionState: () => ({ phase: 'ready' }), subscribe: () => () => {} }),
    commit: async (_base, next) => { if (failCommit) throw Error('Disk full'); state = copy(next); calls.push(['commit']); },
    releaseTerminal: id => calls.push(['removeView', id]),
    workspace: () => ({ controller: { branches: async () => ({ currentRef: 'main', head: 'abcdef' }),
      switchBranch: async (...args) => { calls.push(['switch', ...args]); } } }) };
  return { service: new ApplicationWorkspace(context), context, calls, rules, agentViews, terminals, state: () => state,
    failCommit: () => { failCommit = true; } };
}

test('terminal creation is durable before connection and closure failure retains the existing terminal', async () => {
  const { service, calls, state, failCommit } = workspaceHarness();
  const terminal = JSON.parse(await service.execute('open_terminal', { sessionId: 'remote-task' }));
  assert.deepEqual(calls.map(call => call[0]), ['commit', 'connect']);
  assert.equal(terminal.requiresInteraction, true);
  assert.ok(state().workspaces[0].tabs.some(tab => tab.id === terminal.terminalId));
  assert.equal(JSON.parse(await service.execute('read_terminal', { terminalId: terminal.terminalId, offset: 3, limit: 5 })).output, 'lo wo');
  failCommit();
  await assert.rejects(service.closeTerminal(terminal.terminalId), /Disk full/);
  assert.equal(calls.some(call => call[0] === 'close'), false);
  assert.ok(state().workspaces[0].tabs.some(tab => tab.id === terminal.terminalId));
});

test('forward configuration and deletion use revision checks shared by UI and Agent adapters', async () => {
  const { service, rules, calls } = workspaceHarness();
  const rule = { id: 'rule-1', name: 'Dev server', hostId: host.id, direction: 'local', bindAddress: '127.0.0.1', listenPort: 8888, targetHost: 'localhost', targetPort: 80 };
  const saved = await service.saveForward(rule);
  rules.get(rule.id).targetPort = 81;
  await assert.rejects(service.execute('save_port_forward', { ...rule, ruleId: rule.id, expectedRevision: saved.revision }), /已变化/);
  assert.throws(() => service.removeForward(rule.id, saved.revision), /已变化/);
  assert.equal(calls.filter(call => call[0] === 'save').length, 1);
  const current = JSON.parse(await service.execute('list_port_forwards', {}))[0];
  service.removeForward(rule.id, current.revision);
  assert.equal(rules.has(rule.id), false);
});

test('branch switching blocks the same checkout, allows other projects, and preserves repository revision arguments', async () => {
  const { service, state, calls } = workspaceHarness();
  for (const directory of ['/repo', '/repo/src', '/alias']) {
    state().tasks.push({ ...remoteTask(), id: 'running-sibling', directory, status: 'running' });
    await assert.rejects(service.switchBranch('remote-task', 'feature', 'main', 'abcdef'), /正在执行/);
    state().tasks.pop();
  }
  assert.equal(calls.length, 0);
  state().tasks.push({ ...remoteTask(), id: 'other-project', directory: '/independent', status: 'running' });
  await service.execute('switch_session_branch', { sessionId: 'remote-task', ref: 'feature', currentRef: 'main', head: 'abcdef' });
  assert.deepEqual(calls[0], ['switch', 'feature', 'main', 'abcdef']);
  assert.equal(service.isContextChanging(host.id, '/repo'), false);
});

function remoteFilesHarness() {
  const h = workspaceHarness(), listeners = new Set(), requests = [];
  const port = {
    context: async () => ({ directory: '/repo', repositoryRoot: '/repo', branch: 'main' }),
    list: async (...args) => { requests.push(['list', ...args]); return JSON.stringify({ path: '/repo', entries: [{ kind: 'file', path: 'source.ts' }], more: false }); },
    read: async (...args) => { requests.push(['read', ...args]); return JSON.stringify(args[1] ? { text: 'before', revision: 'a'.repeat(64), size: 6 } :
      { path: args[0], text: 'before', size: 6, binary: false, truncated: false }); },
    write: async (...args) => { requests.push(['write', ...args]); return JSON.stringify({ text: args[2], revision: 'b'.repeat(64), size: args[2].length }); },
    status: async () => { requests.push(['status']); return JSON.stringify({ root: '/repo', branch: 'main', changes: [{ scope: 'working', path: 'source.ts' }] }); },
    history: async (...args) => { requests.push(['history', ...args]); return JSON.stringify({ root: '/repo', commits: [], refs: [], more: false, snapshot: 'git-snapshot' }); },
    diff: async (...args) => { requests.push(['diff', ...args]); return JSON.stringify({ text: '+changed' }); },
    commitFiles: async (...args) => { requests.push(['commitFiles', ...args]); return JSON.stringify([{ path: 'source.ts', scope: 'commit' }]); },
    hasFileEdits: () => false,
    connectionState: () => ({ phase: 'ready', requiresInteraction: false }),
    subscribe: (editable, listener) => { listeners.add(listener); return () => listeners.delete(listener); },
    cancelEdit: () => requests.push(['cancelEdit'])
  };
  h.context.files = (task, target) => { assert.equal(task.directory, '/repo'); assert.equal(target.id, host.id); return port; };
  return { ...h, port, listeners, requests };
}

test('file and Git tools delegate the same bounded native service operations without changing the native selection', async () => {
  const { service, requests, state, listeners } = remoteFilesHarness();
  const before = copy(state());
  assert.equal(JSON.parse(await service.execute('list_workspace_files', { sessionId: 'remote-task', path: 'src', limit: 700 })).entries[0].path, 'source.ts');
  assert.equal(JSON.parse(await service.execute('read_workspace_file', { sessionId: 'remote-task', path: 'source.ts' })).revision, undefined);
  assert.equal(JSON.parse(await service.execute('read_workspace_file', { sessionId: 'remote-task', path: 'source.ts', editable: true })).revision, 'a'.repeat(64));
  await service.execute('read_workspace_git_status', { sessionId: 'remote-task' });
  await service.execute('read_workspace_git_history', { sessionId: 'remote-task', ref: 'refs/heads/main', offset: 80, expectedRevision: 'git-snapshot' });
  await service.execute('read_workspace_git_diff', { sessionId: 'remote-task', path: 'new name.ts', previousPath: 'old name.ts', scope: 'staged' });
  await service.execute('read_workspace_git_diff', { sessionId: 'remote-task', path: 'source.ts', scope: 'commit', commitHash: 'c'.repeat(40), parentHash: 'd'.repeat(40) });
  await service.execute('read_workspace_commit_files', { sessionId: 'remote-task', commitHash: 'c'.repeat(40), parentHash: 'd'.repeat(40) });
  assert.deepEqual(requests, [['list', 'src', 700], ['read', 'source.ts', false], ['read', 'source.ts', true], ['status'],
    ['history', 80, 'refs/heads/main', 80], ['diff', 'new name.ts', 'staged', 'old name.ts', '', ''],
    ['diff', 'source.ts', 'commit', '', 'c'.repeat(40), 'd'.repeat(40)], ['commitFiles', 'c'.repeat(40), 'd'.repeat(40)]]);
  assert.deepEqual(copy(state()), before); assert.equal(listeners.size, 0);
});

test('history pagination rejects a changed native Git snapshot and unsafe paths never reach the service', async () => {
  const { service, requests } = remoteFilesHarness();
  await assert.rejects(service.execute('read_workspace_git_history', { sessionId: 'remote-task', offset: 80, expectedRevision: 'previous-snapshot' }), /历史已变化/);
  requests.length = 0;
  for (const path of ['../outside', '/etc/passwd', 'nested/../../outside', 'name\0other'])
    await assert.rejects(service.execute('read_workspace_file', { sessionId: 'remote-task', path }), /相对/);
  await assert.rejects(service.execute('read_workspace_git_diff', { sessionId: 'remote-task', path: 'file', scope: 'commit', commitHash: 'HEAD; dangerous' }), /提交 ID/);
  await assert.rejects(service.execute('read_workspace_git_diff', { sessionId: 'remote-task', path: 'file', scope: 'working', commitHash: 'a'.repeat(40) }), /仅用于/);
  assert.equal(requests.length, 0);
});

test('file writes retain native drafts and require an explicit standard-save choice plus the existing file revision', async () => {
  const { service, port, requests, state } = remoteFilesHarness();
  const args = { sessionId: 'remote-task', path: 'source.ts', text: 'after', revision: 'a'.repeat(64) };
  const pending = JSON.parse(await service.execute('write_workspace_file', args));
  assert.equal(pending.applied, false); assert.equal(pending.requiresInteraction, true); assert.equal(pending.phase, 'standardFileSave');
  assert.equal(requests.length, 0);
  port.hasFileEdits = () => true;
  await assert.rejects(service.execute('write_workspace_file', { ...args, standardSaveAccepted: true }), /未保存/);
  assert.equal(requests.length, 0);
  port.hasFileEdits = () => false;
  await assert.rejects(service.execute('write_workspace_file', { ...args, revision: 'old', standardSaveAccepted: true }), /版本/);
  port.write = async (...args) => { requests.push(['write', ...args]); throw Error('SFTP revision conflict'); };
  await assert.rejects(service.execute('write_workspace_file', { ...args, standardSaveAccepted: true }), /revision conflict/);
  assert.equal(requests.length, 1); assert.equal(requests[0][2], args.revision);
  assert.equal(state().tasks[0].draft, 'unsent input'); assert.equal(service.isContextChanging(host.id, '/repo'), false);
});

test('remote writes cannot race a native branch switch, active target workspace or another file save', async () => {
  const { service, context, port, state, requests, agentViews } = remoteFilesHarness();
  const args = { sessionId: 'remote-task', path: 'source.ts', text: 'after', revision: 'a'.repeat(64), standardSaveAccepted: true };
  state().tasks.push({ ...remoteTask(), id: 'sibling', status: 'running' });
  await assert.rejects(service.execute('write_workspace_file', args), /正在执行/); state().tasks.pop();
  agentViews.set('remote-task', { busy: false, pendingOperation: true });
  await assert.rejects(service.execute('write_workspace_file', args), /正在执行/); agentViews.clear();
  let releaseBranch;
  context.workspace = () => ({ controller: { switchBranch: () => new Promise(resolve => { releaseBranch = resolve; }) } });
  const switching = service.switchBranch('remote-task', 'refs/heads/feature', 'refs/heads/main', 'head');
  await assert.rejects(service.execute('write_workspace_file', args), /切换分支/); releaseBranch(); await switching;
  let releaseWrite;
  port.write = (...args) => { requests.push(['write', ...args]); return new Promise(resolve => { releaseWrite = resolve; }); };
  const saving = service.execute('write_workspace_file', args);
  await assert.rejects(service.execute('write_workspace_file', args), /保存文件/);
  assert.equal(service.isContextChanging(host.id, '/repo'), true);
  await assert.rejects(service.switchBranch('remote-task', 'refs/heads/feature', 'refs/heads/main', 'head'), /保存文件/);
  state().workspaces[0].tabs.push({ id: 'existing-terminal', kind: 'terminal', label: 'Shell' });
  await assert.rejects(service.writeTerminal('existing-terminal', 'ls'), /切换分支/);
  releaseWrite(JSON.stringify({ revision: 'b'.repeat(64), text: 'after' })); await saving;
  assert.equal(service.isContextChanging(host.id, '/repo'), false);
});

test('new write authentication returns to native UI and cancels only its own pending save', async () => {
  const { service, port, listeners, requests } = remoteFilesHarness();
  port.write = async () => {
    for (const listener of listeners) listener({ phase: 'auth', requiresInteraction: true });
    return new Promise(() => {});
  };
  const args = { sessionId: 'remote-task', path: 'source.ts', text: 'after', revision: 'a'.repeat(64), standardSaveAccepted: true };
  const result = JSON.parse(await service.execute('write_workspace_file', args));
  assert.equal(result.requiresInteraction, true); assert.equal(result.applied, false); assert.equal(result.phase, 'auth');
  assert.deepEqual(requests, [['cancelEdit']]); assert.equal(listeners.size, 0);
  assert.equal(service.isContextChanging(host.id, '/repo'), false);
  port.connectionState = () => ({ phase: 'verify', requiresInteraction: true });
  requests.length = 0;
  const existing = JSON.parse(await service.execute('write_workspace_file', args));
  assert.equal(existing.phase, 'verify'); assert.equal(requests.length, 0, 'a pre-existing native request must never be cancelled');
});

test('a native editor request that was already busy fails without cancellation or draft replacement', async () => {
  const { service, port, requests, listeners } = remoteFilesHarness();
  port.read = async () => { throw Error('文件编辑操作仍在进行'); };
  await assert.rejects(service.execute('read_workspace_file', { sessionId: 'remote-task', path: 'source.ts', editable: true }), /仍在进行/);
  assert.equal(requests.length, 0); assert.equal(listeners.size, 0);
});

test('preview reads report native trust without cancelling the shared command connection', async () => {
  const { service, port, requests, listeners } = remoteFilesHarness();
  port.list = async () => { for (const listener of listeners) listener({ phase: 'verify', requiresInteraction: true }); return new Promise(() => {}); };
  const result = JSON.parse(await service.execute('list_workspace_files', { sessionId: 'remote-task' }));
  assert.equal(result.requiresInteraction, true); assert.equal(result.phase, 'verify');
  assert.equal(requests.length, 0); assert.equal(listeners.size, 0);
});

test('phone workspaces retain native files and reject tools that require an SSH process',async()=>{
  const h=workspaceHarness(),task=model.newGlobalTask();h.state().tasks.push(task);
  const workspace=await h.service.openTool(task.id,'tree');
  assert.deepEqual(Array.from(workspace.tabs,tab=>tab.kind),['tree']);
  for(const kind of ['terminal','ports','git','diff']){
    await assert.rejects(h.service.openTool(task.id,kind),/SSH/);
  }
  assert.equal(h.calls.some(call=>call[0]==='connect'),false);
});
