import test from 'node:test';
import assert from 'node:assert/strict';
import { DeviceBrowserConnection, deviceBrowserTool } from '../../packages/remote/src/device-browser.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';

let screenLocked = false;
const browser = loadEts('entry/src/main/ets/core/browser/LocalBrowserRuntime.ets', {
  '@kit.ArkTS': { url: { URL } }, '@kit.BasicServicesKit': { deviceInfo: { deviceType: '2in1', distributionOSApiVersion: 260001 },
    screenLock: { isScreenLocked: async () => screenLocked } }
}, { canIUse: () => true, setTimeout, clearTimeout });
const { AgentRpcClient } = loadEts('entry/src/main/ets/core/agent/AgentRpcClient.ets', {}, { setTimeout, clearTimeout });
const { LocalBrowserRuntime } = browser;

test('a new HiShell run can open its App browser without a mounted pane or manual authorization', async () => {
  let client;
  const socket = { writableLength: 0, write: line => client.receive(line) };
  const bridge = new DeviceBrowserConnection(socket);
  const calls = [];
  let opens = 0;
  let selected = 'task';
  let detachPane;
  const detachPresenter = LocalBrowserRuntime.attachPresenter({
    available: (host, task) => host === 'hishell' && task === selected,
    async show(hostId, taskId, current) {
      assert.equal(current(), true);
      opens++;
      setTimeout(() => {
        detachPane = LocalBrowserRuntime.attachPane({ hostId, taskId, visible: () => true, async execute(request) {
          calls.push(request.action);
          if (request.action === 'snapshot') return { title: 'Test', nodes: [{ ref: 's1-1', tag: 'button', label: 'Test', clickable: true }] };
          if (request.action === 'open') return { url: request.url, sent: true };
          return { sent: true };
        } });
      }, 1);
    }
  });
  assert.equal(LocalBrowserRuntime.available('hishell', 'task'), true, 'must not require an already open browser');
  client = new AgentRpcClient({ async send(line) {
    const request = JSON.parse(line);
    assert.equal(request.method, 'browser.reply');
    const accepted = bridge.reply(request.params.browserReply);
    client.receive(JSON.stringify({ v: 3, id: request.id, result: { accepted } }) + '\n');
  } }, () => assert.fail('Browser messages must not appear as conversation events'), () => {}, request => {
    if (request.requestId !== 'run-one') throw Error('Not authorized for this run.');
    return LocalBrowserRuntime.call('hishell', request, () => true);
  });
  try {
    const call = bridge.bind('task', 'run-one', () => true);
    const tool = deviceBrowserTool(call);
    const signal = new AbortController().signal;
    const opened = await tool.execute('open', { action: 'open', url: 'https://example.com/' }, signal);
    assert.equal(opened.structuredContent.url, 'https://example.com/');
    const snapshot = await tool.execute('a', { action: 'snapshot' }, signal);
    assert.equal(JSON.parse(snapshot.content[0].text).nodes[0].ref, 's1-1');
    await tool.execute('b', { action: 'click', ref: 's1-1' }, signal);
    await assert.rejects(bridge.bind('task', 'other-run', () => true)({ action: 'screenshot' }, signal), /Not authorized/);
    selected = 'different-chat';
    await assert.rejects(tool.execute('c', { action: 'snapshot' }, signal), /foreground chat that started this run/);
    assert.equal(opens, 1);
    assert.deepEqual(calls, ['open', 'snapshot', 'click']);
  } finally { client.close(); bridge.reset(); detachPane?.(); detachPresenter(); }
});

test('switching away and back cannot revive an in-flight call to a retained tab', async () => {
  let epoch = 0, release, resolveStart;
  const started = new Promise(resolve => { resolveStart = resolve; });
  const pending = new Promise(resolve => { release = resolve; });
  const detachPresenter = LocalBrowserRuntime.attachPresenter({ available: () => true, epoch: () => epoch,
    show: () => assert.fail('The retained page should already be mounted') });
  const detachPane = LocalBrowserRuntime.attachPane({ hostId: 'hishell', taskId: 'task', visible: () => true,
    async execute(_request, current) {
      resolveStart(); await pending;
      assert.equal(current(), false);
      return { sent: true };
    } });
  try {
    const call = LocalBrowserRuntime.call('hishell', { id: 'click', requestId: 'run', sessionId: 'task', action: 'click', ref: 's1-1' }, () => true);
    const rejection = assert.rejects(call, /browser session ended/);
    await started;
    epoch += 2;
    release();
    await rejection;
  } finally { detachPane(); detachPresenter(); }
});

test('a native opt-in may use a hidden tab from its own chat without raising it, but real background revokes it', async () => {
  let selected = 'a', foreground = true, epoch = 0;
  let hide, prepared = 0;
  const detachPresenter = LocalBrowserRuntime.attachPresenter({
    available: (host, task) => foreground && host === 'hishell' && task === selected,
    epoch: () => epoch,
    continuationAllowed: (host, task) => foreground && host === 'hishell' && ['a','b'].includes(task),
    async show() { assert.fail('The hidden browser must not replace the visible chat'); },
    prepareHidden(hostId, taskId) {
      prepared++;
      hide = LocalBrowserRuntime.attachPane({ hostId, taskId, visible: () => selected === taskId,
        retained: () => foreground, async execute(request, current) {
          assert.ok(current()); assert.equal(taskId, 'a'); assert.equal(request.sessionId, 'a');
          return { url: request.url, sent: true };
        } });
    }
  });
  const request = { id: 'browser-1', requestId: 'run', sessionId: 'a', action: 'open', url: 'https://example.com/' };
  try {
    const optIn = LocalBrowserRuntime.continueAfterSwitch('hishell', 'a');
    assert.ok(optIn);
    selected = 'b'; epoch++;
    assert.equal(LocalBrowserRuntime.continueAfterSwitch('hishell', 'a'), undefined);
    assert.equal(LocalBrowserRuntime.available('hishell', 'a', optIn), true);
    await assert.rejects(LocalBrowserRuntime.call('hishell', request, () => true), /foreground chat/);
    assert.equal((await LocalBrowserRuntime.call('hishell', request, () => true, optIn)).url, request.url);
    assert.equal(prepared, 1); assert.equal(selected, 'b');
    assert.equal(LocalBrowserRuntime.available('another-host', 'a', optIn), false);
    assert.equal(optIn.current('hishell', 'b'), false);
    foreground = false;
    LocalBrowserRuntime.revokeContinuations();
    assert.equal(LocalBrowserRuntime.available('hishell', 'a', optIn), false);
    foreground = true;
    assert.equal(LocalBrowserRuntime.available('hishell', 'a', optIn), false);
    await assert.rejects(LocalBrowserRuntime.call('hishell', request, () => true, optIn), /foreground chat/);
  } finally { hide?.(); detachPresenter(); }
});

test('desktop minimization allows only an opted-in mounted tab, never a new pane or a locked screen', async () => {
  let foreground = true, quota = true, executed = 0;
  LocalBrowserRuntime.setBackgroundPolicy(() => !foreground && quota, () => {});
  const detach = LocalBrowserRuntime.attachPresenter({ available: () => foreground,
    continuationAllowed: () => foreground || LocalBrowserRuntime.backgroundAllowed(),
    async show() { assert.fail('Minimizing must not raise the browser'); },
    prepareHidden() { assert.fail('Minimizing must not mount a new browser'); } });
  const request = { id: 'snapshot', requestId: 'run', sessionId: 'task', action: 'snapshot' };
  let closeTab;
  try {
    const permit = LocalBrowserRuntime.continueAfterSwitch('hishell', 'task');
    foreground = false;
    await assert.rejects(LocalBrowserRuntime.call('hishell', request, () => true, permit), /browser is not open/);
    closeTab = LocalBrowserRuntime.attachPane({ hostId:'hishell', taskId: 'task', visible: () => foreground,
      retained: () => LocalBrowserRuntime.backgroundAllowed(), async execute() { executed++; return {title:'Original page',nodes:[]}; } });
    await assert.rejects(LocalBrowserRuntime.call('hishell', request, () => true), /foreground chat/);
    assert.equal((await LocalBrowserRuntime.call('hishell', request, () => true, permit)).title, 'Original page');
    screenLocked = true;
    await assert.rejects(LocalBrowserRuntime.call('hishell', request, () => true, permit), /device is locked/);
    screenLocked = false; quota = false;
    await assert.rejects(LocalBrowserRuntime.call('hishell', request, () => true, permit), /foreground chat/);
    assert.equal(executed, 1);
  } finally { screenLocked = false; closeTab?.(); detach(); LocalBrowserRuntime.setBackgroundPolicy(() => false, () => {}); }
});

test('a stuck callback is bounded and overlapping requests receive errors instead of being dropped', async () => {
  const replies = [];
  let late, current, client;
  const hung = new Promise(resolve => { late = resolve; });
  client = new AgentRpcClient({ async send(line) {
    const frame = JSON.parse(line);
    replies.push(frame.params.browserReply);
    client.receive(JSON.stringify({ v: 3, id: frame.id, result: { accepted: true } }) + '\n');
  } }, () => {}, () => {}, async (request, valid) => {
    if (request.id === 'hung') { current = valid; return hung; }
    return { title:'Ready', nodes:[] };
  }, 24);
  const request = id => client.receive(JSON.stringify({ v: 3, browser:{ id, sessionId:'task', requestId:'run', action:'snapshot' } })+'\n');
  try {
    request('hung'); request('overlap');
    assert.match(replies[0].error, /another browser request/i);
    await new Promise(resolve => setTimeout(resolve, 38));
    assert.match(replies[1].error, /did not finish/);
    assert.equal(current(), false);
    request('new'); late({title:'Late',nodes:[]});
    await new Promise(resolve => setTimeout(resolve, 1));
    assert.deepEqual(replies.map(reply => reply.id), ['overlap','hung','new']);
    assert.equal(replies[2].result.title, 'Ready');
  } finally { client.close(); }
});

test('a recovery bookmark cannot reopen a replaced renderer or borrow background authority', async () => {
  let visible = true, renderer = 1, executions = 0;
  const detach = LocalBrowserRuntime.attachPresenter({ available: () => visible, continuationAllowed: () => true,
    prepareHidden() { assert.fail('A restored tab must never open in the background'); }, async show() { assert.fail('A replaced tab must not reopen'); } });
  const close = LocalBrowserRuntime.attachPane({ hostId:'', taskId:'global', visible:() => visible, retained:() => true,
    retainedRenderer:() => renderer, async execute() { executions++; return {title:'Original', nodes:[]}; } });
  try {
    const old = LocalBrowserRuntime.rememberTab('', 'global');
    const request = { id:'one', requestId:'run', sessionId:'global', action:'snapshot' };
    const optIn = LocalBrowserRuntime.continueAfterSwitch('', 'global');
    assert.equal((await LocalBrowserRuntime.call('', request, () => true, undefined, old)).title,'Original');
    visible = false;
    await assert.rejects(LocalBrowserRuntime.call('', request, () => true, optIn, old), /foreground chat/);
    visible = true; renderer++;
    await assert.rejects(LocalBrowserRuntime.call('', request, () => true, undefined, old), /original browser page was released/);
    assert.equal(executions,1);
  } finally { close(); detach(); }
});

test('only local HiShell can install a browser callback; malformed browser messages are not requests', () => {
  assert.equal(browser.localArkWebHost({ localEnvironment: 'hishell', hostname: '127.0.0.1' }), true);
  assert.equal(browser.localArkWebHost({ localEnvironment: 'hishell', hostname: 'example.com' }), false);
  assert.equal(browser.localArkWebHost({ localEnvironment: 'linux' }), false);
  assert.equal(browser.localArkWebHost({ hostname: '127.0.0.1' }), false);
  assert.equal(browser.browserAddress('https://name:pass@example.com/path'), undefined);
  assert.equal(browser.browserAddress('file:///data/private'), undefined);
  assert.equal(browser.browserAddress('https://example.com/path').url, 'https://example.com/path');
  const frame = { v: 3, browser: { id: 'ask-1', requestId: 'run-one', sessionId: 'task', action: 'snapshot' } };
  let closed = 0;
  const send = () => assert.fail('An unscoped device must never respond to browser requests');
  new AgentRpcClient({ send }, () => {}, () => closed++).receive(JSON.stringify(frame) + '\n');
  new AgentRpcClient({ send }, () => {}, () => closed++, () => assert.fail('Invalid frame accepted'))
    .receive(JSON.stringify({ ...frame, id: 'unexpected' }) + '\n');
  assert.equal(closed, 2);
});
