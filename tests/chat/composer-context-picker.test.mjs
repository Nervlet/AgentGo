import { zh } from '../helpers/localization.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { test } from 'node:test';
const plain = value => JSON.parse(JSON.stringify(value));
function picker(clock = { setTimeout, clearTimeout }) {
  const source = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/ComposerContextPicker.ets', import.meta.url), 'utf8');
  const compiled = compileArkUIController(source, 'ComposerContextPicker');
  const module = { exports: {} };
  runEts(compiled, { module, exports: module.exports, setTimeout: clock.setTimeout, clearTimeout: clock.clearTimeout, Scroller: class { scrollTo() {} } });
  const p = new module.exports.ComposerContextPicker(); p.taskId = 'a'; p.hostId = 'h1'; p.selectionEnabled = true;
  return p;
}
function deferred() { let resolve, reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no; }); return { promise, resolve, reject }; }

test('machine, project, optional branch and Worktree fit the composer and keep full hit areas', () => {
  const p = picker();
  p.projectId = 'p1';
  for (const width of [245, 256, 296, 355, 356, 420, 490, 900]) {
    p.availableWidth = width;
    for (const branch of ['', 'feature/very-long-branch-name']) {
      p.branch = branch;
      const fields = branch ? ['machine', 'project', 'branch'] : ['machine', 'project'];
      const sizes = [...fields.map(name => p.pillMaxWidth(name)), p.worktreeWidth()];
      assert.ok(sizes.every(size => size >= 44), String(width));
      assert.ok(sizes.reduce((a, b) => a + b) + sizes.length * 6 <= width + 0.01, String(width));
    }
  }
});

test('browsing a machine is provisional and filters project identities without altering the current environment', () => {
  const p = picker(); let switches = 0; p.onProject = () => switches++; p.onGlobal = () => switches++;
  p.hosts = [{ id: 'h1', name: 'Dev', hostname: 'dev' }, { id: 'h2', name: 'Remote', hostname: 'remote' }, { id: 'old', name: 'Old', removed: true }];
  p.projects = [
    { id: 'p1', name: 'App', locations: [{ hostId: 'h1', directory: '/first' }] },
    { id: 'p2', name: 'App', locations: [{ hostId: 'h2', directory: '/second' }] },
    { id: 'p3', name: 'Project with archived sessions', locations: [{ hostId: 'h2', directory: '/old' }] }
  ]; p.projectId = 'p1';
  p.open('machine'); p.browse('h2');
  assert.equal(p.menu, 'project'); assert.equal(p.hostLabel(), 'Remote');
  assert.deepEqual(plain(p.matchingProjects()).map(project => project.id), ['p2', 'p3']);
  for (const width of [390, 980, 270]) { p.availableWidth = width; assert.equal(p.menu, 'project'); assert.equal(p.browsingHostId, 'h2'); assert.ok(p.menuWidth() <= width); }
  assert.equal(switches, 0); assert.equal(p.hostId, 'h1'); assert.equal(p.projectId, 'p1');
  p.close(); p.open('project'); assert.equal(p.browsingHostId, 'h1');
  p.query = '/FIRST'; assert.deepEqual(plain(p.matchingProjects()).map(project => project.id), ['p1']);
  p.query = ''; assert.equal(p.matchingHosts().length, 2);
});

test('closing, hiding or switching session ignores late branch responses and keeps the next menu intact', async () => {
  for (const change of ['close', 'task', 'hide']) {
    const p = picker(), d = deferred(); p.onBranches = () => d.promise;
    const reading = p.loadBranches(); assert.equal(p.loading, true);
    if (change === 'close') p.close();
    if (change === 'task') { p.taskId = 'b'; p.taskChanged(); }
    if (change === 'hide') { p.visible = false; p.visibilityChanged(); }
    p.open('machine'); d.resolve({ currentRef: 'old', head: 'old', branches: [{ ref: 'old', name: 'old' }] }); await reading;
    assert.equal(p.choices.branches.length, 0); assert.equal(p.error, ''); assert.equal(p.loading, false); assert.equal(p.menu, 'machine');
  }
});

test('only the latest branch read publishes and a failed read remains retryable', async () => {
  const p = picker(), old = deferred(), recent = deferred(); let count = 0;
  p.onBranches = () => (++count === 1 ? old.promise : recent.promise);
  const first = p.loadBranches(), second = p.loadBranches();
  recent.resolve({ currentRef: 'new', head: 'new', branches: [] }); await second;
  old.reject(Error('old failure')); await first; assert.equal(p.choices.head, 'new'); assert.equal(p.error, '');
  p.onBranches = async () => { throw Error('offline'); }; await p.loadBranches(); assert.equal(p.error, 'offline'); assert.equal(p.loading, false);
  p.onBranches = async () => ({ currentRef: 'main', head: 'current', branches: [] }); await p.loadBranches(); assert.equal(p.error, '');
});

test('branch choice is single flight, retains remote errors and cannot mutate a locked session', async () => {
  const p = picker(), d = deferred(), calls = []; p.menu = 'branch';
  p.choices = { currentRef: 'refs/heads/main', head: 'abc', branches: [] };
  const feature = { ref: 'refs/heads/feature', name: 'feature', remote: false };
  p.onBranch = (...args) => { calls.push(args); return d.promise; };
  const switching = p.selectBranch(feature); await p.selectBranch(feature);
  assert.equal(calls.length, 1); assert.deepEqual(calls[0], ['a', feature.ref, 'refs/heads/main', 'abc']);
  d.reject(Error('uncommitted changes')); await switching;
  assert.equal(p.menu, 'branch'); assert.equal(p.error, 'uncommitted changes'); assert.equal(p.switching, false);
  p.selectionEnabled = false; await p.selectBranch(feature); assert.equal(calls.length, 1);
  p.selectionEnabled = true; p.onBranch = async () => {}; await p.selectBranch(feature); assert.equal(p.menu, '');
});

test('a late checkout result cannot close or contaminate another session menu', async () => {
  const p = picker(), d = deferred(); p.onBranch = () => d.promise;
  const switching = p.selectBranch({ ref: 'refs/heads/feature' });
  p.taskId = 'b'; p.taskChanged(); p.open('project');
  d.reject(Error('old failure')); await switching;
  assert.equal(p.menu, 'project'); assert.equal(p.error, ''); assert.equal(p.switching, false);
});

test('Worktree enables directly once, keeps failures inline and allows retry without optimistic selection', async () => {
  const p = picker(), d = deferred(), calls = []; p.projectId = 'p1'; p.menu = 'project';
  p.onWorktree = (taskId, enabled) => { calls.push([taskId, enabled]); return d.promise; };
  const enabling = p.toggleWorktree(); await p.toggleWorktree();
  assert.deepEqual(calls, [['a', true]]); assert.equal(p.menu, ''); assert.equal(p.worktreeChanging, true); assert.equal(p.worktree, false);
  p.open('machine'); assert.equal(p.menu, '');
  d.reject(Error('Create an initial commit first')); await enabling;
  assert.equal(p.worktreeError, 'Create an initial commit first'); assert.equal(p.worktreeChanging, false); assert.equal(p.worktree, false);
  p.onWorktree = async (taskId, enabled) => { calls.push([taskId, enabled]); p.worktree = enabled; };
  await p.toggleWorktree(); assert.equal(p.worktreeError, ''); assert.equal(p.worktree, true);
  await p.toggleWorktree(); assert.equal(p.worktree, false); assert.deepEqual(calls, [['a', true], ['a', true], ['a', false]]);
});

test('Worktree rejects unavailable contexts and ignores failures after changing session or disposal', async () => {
  for (const lock of ['globalSession', 'changing', 'switching']) {
    const p = picker(); p.projectId = 'p1'; let calls = 0; p.onWorktree = async () => { calls++; };
    p[lock] = true;
    await p.toggleWorktree(); assert.equal(calls, 0, lock);
  }
  for (const change of ['session', 'dispose']) {
    const p = picker(), d = deferred(); p.projectId = 'p1'; p.onWorktree = () => d.promise;
    const enabling = p.toggleWorktree();
    if (change === 'session') { p.taskId = 'b'; p.taskChanged(); } else p.aboutToDisappear();
    d.reject(Error('old failure')); await enabling; assert.equal(p.worktreeError, '');
  }
});

 test('Worktree remains clickable in an existing session and requests cancellation when selected', async () => {
 const p=picker();p.projectId='p';p.selectionEnabled=false;p.worktree=true;const calls=[];
 p.onWorktree=async(...args)=>calls.push(args);await p.toggleWorktree();assert.deepEqual(calls,[['a',false]]);
 });

test('an unavailable environment or managed branch is explained inline instead of a toast and clears with the pill or session', () => {
  const p = picker(); let toasts = 0; p.selectionEnabled = false;
  p.getUIContext = () => ({ getPromptAction: () => ({ showToast: () => { toasts++; } }) });
  p.open('machine'); assert.equal(p.menu, ''); assert.equal(p.notice, 'machine:fixed');
  assert.equal(p.noticeText(), zh('chat_this_chat_s_environment_is_fixed_start_a_new_chat_to_switch_envir'));
  p.open('project'); assert.equal(p.notice, 'project:fixed', 'another pill keeps the explanation');
  p.open('project'); assert.equal(p.notice, '', 'tapping the same pill again dismisses it');
  p.open('project'); p.taskId = 'b'; p.taskChanged(); assert.equal(p.notice, '');
  p.selectionEnabled = true; p.worktree = true; p.open('branch');
  assert.equal(p.menu, ''); assert.equal(p.noticeText(), zh('chat_this_chat_manages_the_branch_of_its_isolated_workspace'));
  p.open('machine'); assert.equal(p.menu, 'machine'); assert.equal(p.notice, '');
  assert.equal(toasts, 0);
});

test('connection progress waits 800ms, preserves the machine label and ignores canceled timers', () => {
  const timers=new Map(); let next=0;
  const p=picker({setTimeout:(callback,delay)=>{assert.equal(delay,800);timers.set(++next,callback);return next;},clearTimeout:id=>timers.delete(id)});
  p.hostName='Long host name'; p.connectionBusy=true; p.syncConnectionProgress();
  assert.equal(p.connectionProgress,false); assert.equal(p.pillLabel('machine'),'Long host name');
  const stale=[...timers.values()][0];
  p.connectionBusy=false; p.syncConnectionProgress(); stale();
  assert.equal(p.connectionProgress,false); assert.equal(timers.size,0);
  p.connectionBusy=true; p.syncConnectionProgress(); [...timers.values()][0]();
  assert.equal(p.connectionProgress,true); assert.equal(p.pillLabel('machine'),'Long host name');
  p.connectionBusy=false; p.syncConnectionProgress(); assert.equal(p.connectionProgress,false);
});
test('session changes, hiding and disappearance clear connection progress and fence late callbacks', () => {
  for(const action of ['task','hide','disappear']) {
    const timers=new Map();let next=0;
    const p=picker({setTimeout:callback=>{timers.set(++next,callback);return next;},clearTimeout:id=>timers.delete(id)});
    p.connectionBusy=true;p.syncConnectionProgress(); const old=[...timers.values()][0];
    if(action==='task'){p.taskId='b';p.taskChanged();}
    else if(action==='hide'){p.visible=false;p.visibilityChanged();}
    else p.aboutToDisappear();
    old(); assert.equal(p.connectionProgress,false);
    if(action==='task'){[...timers.values()][0]();assert.equal(p.connectionProgress,true);}
    else assert.equal(timers.size,0);
    p.aboutToDisappear();
  }
});
