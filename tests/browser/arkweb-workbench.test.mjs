import test from 'node:test';
import assert from 'node:assert/strict';
import { fixture, harness, model, workbenchBrowser } from '../helpers/workbench-harness.mjs';

const { LocalBrowserRuntime } = workbenchBrowser;

for (const width of [480, 1280]) {
  test(`a HiShell callback reveals the browser from a collapsed tools pane at ${width} vp without waiting for storage`, async () => {
    const state = fixture();
    const host = Object.assign(state.hosts[0], { hostname: '127.0.0.1', localEnvironment: 'hishell' });
    const task = state.tasks[0];
    task.draft = 'Keep this draft';
    const h = harness();
    const { index } = h;
    h.open(state);
    index.viewportWidth = width;
    index.restore = () => {};
    index.aboutToAppear();
    h.application.workspace.openTool = () => assert.fail('Revealing the browser should not wait for a command commit');
    let detachPane;
    try {
      assert.equal(index.toolsOpen, false);
      assert.equal(model.activeWorkspaceTool(index.workspace()).kind, 'git');
      assert.ok(LocalBrowserRuntime.available(host.id, task.id));
      assert.equal(index.toolsOpen, false, 'advertising the tool does not open the pane');
      const url = 'https://example.com/';
      const open = () => LocalBrowserRuntime.call(host.id, { id: 'browser-1', requestId: 'run-1', sessionId: task.id, action: 'open', url }, () => true);
      const result = open();
      void result.catch(() => {}); // Keep assertion failures from leaving an unhandled browser callback.
      assert.equal(index.toolsOpen, true);
      assert.equal(index.activeToolKind(), 'browser');
      assert.equal(model.activeWorkspaceTool(index.workspace()).kind, 'git');
      assert.equal(index.selectedTaskId, task.id);
      assert.equal(index.task().draft, 'Keep this draft');
      assert.equal(index.toolFullscreen(), false);
      assert.equal(index.chatVisible(), width === 1280);
      assert.deepEqual(h.calls.connects, []);
      assert.deepEqual(h.calls.saves, []);
      detachPane = LocalBrowserRuntime.attachPane({ hostId: host.id, taskId: task.id, visible: () => index.toolsOpen,
        async execute(request, current) {
          assert.equal(current(), true);
          assert.equal(request.action, 'open');
          return { url: request.url, sent: true };
        } });
      assert.equal((await result).url, url);
      index.setToolsVisible(false);
      assert.equal((await open()).url, url);
      assert.equal(index.browserTabs.filter(tab => tab.taskId === task.id && tab.resident).length, 1);
      assert.equal(index.workspace().tabs.some(tab => tab.kind === 'browser'), false);
    } finally { detachPane?.(); index.detachBrowserPresenter(); }
  });
}

test('the global chat uses the same on-demand pane without an SSH host', async () => {
  const state = fixture();
  const task = model.newGlobalTask();
  state.tasks.push(task);
  state.workspaces.push(model.newWorkspace('', ''));
  state.selectedTaskId = task.id;
  const h = harness(); h.open(state);
  const { index } = h;
  index.viewportWidth = 480;
  index.restore = () => {};
  index.aboutToAppear();
  try {
    assert.equal(index.toolsOpen, false);
    assert.equal(LocalBrowserRuntime.available('', task.id), true);
    await index.openTool('browser');
    assert.equal(index.activeToolKind(), 'browser');
    assert.equal(model.activeWorkspaceTool(index.workspace()).kind, 'tree');
    index.setToolsVisible(false);
    await index.showLocalBrowser('', task.id, () => true);
    assert.equal(index.toolsOpen, true);
    assert.equal(index.chatVisible(), false);
    assert.equal(index.toolFullscreen(), false);
    assert.deepEqual(h.calls.connects, []);
    index.returnToChat();
    assert.equal(index.selectedTaskId, task.id);
    assert.equal(index.chatVisible(), true);
  } finally { index.detachBrowserPresenter(); }
});

test('two global chats sharing one Files workspace return to their own resident browser', async () => {
  const state = fixture();
  const [a, b] = [model.newGlobalTask(), model.newGlobalTask()];
  state.tasks.push(a, b);
  state.workspaces.push(model.newWorkspace('', ''));
  state.selectedTaskId = a.id;
  const h = harness(); h.open(state);
  const { index } = h;
  index.restore = () => {};
  index.aboutToAppear();
  const open = task => index.showLocalBrowser('', task.id, () => true);
  const take = task => LocalBrowserRuntime.call('', { id: 'read', requestId: 'run', sessionId: task.id, action: 'snapshot' }, () => true);
  const select = task => { index.selectTask(task); index.onSelectedTaskChanged(); };
  const page = (taskId, title) => LocalBrowserRuntime.attachPane({ hostId: '', taskId,
    visible: () => index.selectedTaskId === taskId && index.browserPaneVisible(), async execute() { return { title, nodes: [] }; } });
  let closeA, closeB;
  try {
    await open(a);
    closeA = page(a.id, 'A: original DOM');
    select(b);
    assert.equal(index.toolsOpen, false, 'B has not opened a browser, even though it shares the Files workspace');
    assert.equal(index.activeToolKind(), 'tree');
    assert.equal(index.browserTabs.length, 1);
    await assert.rejects(take(a), /active chat changed/);
    await open(b);
    closeB = page(b.id, 'B: original DOM');
    assert.equal((await take(b)).title, 'B: original DOM');
    select(a);
    assert.equal(index.toolsOpen, true);
    assert.equal((await take(a)).title, 'A: original DOM');
    index.setToolsVisible(false);
    select(b);
    assert.equal(index.toolsOpen, true);
    assert.equal((await take(b)).title, 'B: original DOM');
    select(a);
    assert.equal(index.toolsOpen, false);
    assert.deepEqual(Array.from(index.browserTabs.filter(tab => tab.resident), tab => tab.taskId).sort(), [a.id, b.id].sort());
    index.tasks = index.tasks.filter(task => task.id !== b.id);
    index.pruneBrowserTabs();
    assert.equal(index.browserTabs.some(tab => tab.taskId === b.id), false);
    assert.equal(index.workspace().toolsVisible, false);
  } finally { closeA?.(); closeB?.(); index.detachBrowserPresenter(); }
});

test('an inactive or ordinary SSH session cannot reveal a local browser pane', async () => {
  const h = harness();
  const state = h.open();
  const host = state.hosts[0];
  const task = state.tasks[0];
  const { index } = h;
  assert.match(index.localBrowserBlock(host.id, task.id), /not supported/);
  Object.assign(index.hosts[0], { hostname: '127.0.0.1', localEnvironment: 'hishell' });
  assert.match(index.localBrowserBlock(host.id, state.tasks[1].id), /active chat changed/);
  await assert.rejects(index.showLocalBrowser(host.id, task.id, () => false), /run is no longer active/);
  index.workbenchForeground = false;
  await assert.rejects(index.showLocalBrowser(host.id, task.id, () => true), /in the background/);
  assert.equal(index.toolsOpen, false);
  assert.equal(model.activeWorkspaceTool(index.workspace()).kind, 'git');
});
