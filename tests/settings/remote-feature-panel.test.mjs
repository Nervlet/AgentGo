import { zh } from '../helpers/localization.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
const source = readFileSync(new URL('../../entry/src/main/ets/features/settings/components/RemoteFeaturePanel.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'RemoteFeaturePanel');
function fixture(feature = 'web-access') {
  const calls = []; let release, listener;
  const result = { exports: {} }, runtime = { subscribe: callback => { listener = callback; return () => { listener = undefined; }; },
    status: async (id, target) => { if (target === 'old') await new Promise(resolve => release = resolve); return { id, revision: '1', installed: false, message: '', state: 'not-installed', target }; },
    install: async (...args) => calls.push(args) };
  runEts(compiled, { exports: result.exports, setTimeout, clearTimeout,
    require(name) {
      if (name === '../../../core/application/ApplicationIntegrations') return { ApplicationIntegrations: {
        installPlugin: (...args) => runtime.install(...args), configurePlugin: (...args) => runtime.save(...args) } };
      assert.equal(name, '../../../core/application/PluginService');
      return { PluginService: { subscribe: runtime.subscribe, get: async (id, target) => ({ curated: await runtime.status(id, target) }) } };
    } });
  const page = new result.exports.RemoteFeaturePanel(); page.active = true; page.featureId = feature;
  return { page, runtime, calls, emit: (target, curated) => listener?.({ targetId: target, curated }), unblock: () => release?.() };
}
test('selected host survives resizing; deleted hosts clear state and stale responses cannot replace the new target', async () => {
  const h = fixture(); h.page.targetId = 'new'; await h.page.refresh();
  for (const width of [320, 1200, 680, 320]) h.page.viewportWidth = width;
  assert.equal(h.page.targetId, 'new'); assert.equal(h.page.states.length, 1);
  // Hold the old-host read, then switch to another host before they complete.
  const releases = [];
  h.runtime.status = async (id, target) => { if (target === 'old') await new Promise(resolve => releases.push(resolve)); return { id, target, revision: '1', installed: false, state: 'not-installed' }; };
  h.page.targetId = 'old';
  const stale = h.page.refresh(); h.page.targetId = 'new'; h.page.contextChanged(); await new Promise(setImmediate);
  releases.forEach(resolve => resolve()); await stale;
  assert.equal(h.page.targetId, 'new'); assert.ok(h.page.states.every(state => state.target === 'new'));
  h.page.targetId = ''; h.page.contextChanged(); assert.equal(h.page.targetId, ''); assert.equal(h.page.states.length, 0);
  h.page.aboutToDisappear();
});
test('browser engine wait exposes the owning conversations and opens the selected host task without keeping stale actions', () => {
  const h = fixture(), opened = [];
  h.page.targetId = 'selected-host'; h.page.tasks = [{ id: 'phone-task', title: '手机上的浏览器任务' }];
  const blocker = { sessionId: 'phone-task', title: 'phone-task' };
  h.page.states = [{ id: 'agent-browser', state: 'waiting', message: '等待浏览器任务结束', blockingSessions: [blocker] }];
  h.page.onOpenTask = (...args) => opened.push(args);
  assert.equal(h.page.label('agent-browser'), zh('settings_waiting_for_tasks_414'));
  assert.equal(h.page.state('agent-browser').message, zh('remote_waiting_for_browser_tasks_to_finish_272'));
  assert.equal(h.page.blockerTitle(blocker), '手机上的浏览器任务');
  assert.equal(h.page.blockers('web-access').length, 0);
  h.page.openBlocker('phone-task'); assert.deepEqual(opened, [['selected-host', 'phone-task']]);
  h.page.states = []; h.page.openBlocker('phone-task'); assert.equal(opened.length, 1);
});

test('one switch covers installation and enablement; states only appear when the switch cannot express them', () => {
  const h = fixture();
  for (const [state, label, action, on] of [
    [{ installed: false, enabled: false, state: 'not-installed', message: '' }, '', '', false],
    [{ installed: true, enabled: true, state: 'ready', message: '' }, '', '', true],
    [{ installed: true, enabled: false, state: 'disabled', message: '' }, '', '', false],
    [{ installed: false, enabled: false, state: 'installing', message: '正在安装依赖' }, '正在安装', '', true],
    [{ installed: true, enabled: true, state: 'ready', message: '校验失败' }, '需要检查', '重试', true],
    [{ installed: false, enabled: false, state: 'interrupted', message: '安装被中断' }, '安装被中断', '重试', false]
  ]) {
    h.page.states = [{ id: 'web-access', ...state }];
    assert.equal(h.page.label('web-access'), label); assert.equal(h.page.action('web-access'), action);
    assert.equal(h.page.switchOn('web-access'), on);
  }
});

test('turning on an uninstalled feature installs it; root browsers need the sandbox exception first', async () => {
  const h = fixture(); h.page.targetId = 'new'; await h.page.refresh();
  h.runtime.save = async (...args) => { h.calls.push(['save', ...args]); };
  await h.page.toggle('web-access', false); assert.equal(h.calls.length, 0);
  await h.page.toggle('web-access', true); assert.deepEqual(h.calls[0], ['web-access', 'new', '1']);
  const browser = fixture('agent-browser'); browser.page.targetId = 'new'; await browser.page.refresh();
  browser.page.states = browser.page.states.map(state => ({ ...state, rootUser: true, noSandbox: false }));
  assert.equal(browser.page.canToggle('agent-browser'), false);
  browser.page.states = browser.page.states.map(state => ({ ...state, noSandbox: true }));
  assert.equal(browser.page.canToggle('agent-browser'), true); browser.page.aboutToDisappear();
  h.page.states = h.page.states.map(state => state.id === 'web-access' ? { ...state, installed: true, enabled: true } : state);
  await h.page.toggle('web-access', false); assert.equal(h.calls.at(-1)[0], 'save'); assert.equal(h.calls.at(-1)[3].enabled, false);
  h.page.aboutToDisappear();
});

test('curated page submits installation and sandbox settings through the shared application commands', async () => {
  const h = fixture(); h.page.targetId = 'new'; await h.page.refresh();
  await h.page.install('web-access'); await new Promise(setImmediate); assert.deepEqual(h.calls[0], ['web-access', 'new', '1']);
  h.page.aboutToDisappear();
  const browser = fixture('agent-browser'); browser.page.targetId = 'new'; await browser.page.refresh();
  browser.runtime.save = async (...args) => { browser.calls.push(args); };
  await browser.page.configure('agent-browser', false, true);
  assert.equal(browser.calls[0][0], 'agent-browser'); assert.equal(browser.calls[0][1], 'new');
  assert.equal(browser.calls[0][2].enabled, false); assert.equal(browser.calls[0][2].noSandbox, true); assert.equal(browser.calls[0][3], '1');
  browser.page.aboutToDisappear();
});


test('hidden or local catalog contexts never fetch remote plugins and stale responses stay hidden',async()=>{
 const h=fixture(),reads=[];
 h.runtime.status=async(id,target)=>{reads.push([id,target]);return{id,target};};
 h.page.targetId='';h.page.contextChanged();await h.page.refresh();assert.equal(reads.length,0);
 h.page.targetId='remote';h.page.visible=false;h.page.contextChanged();await h.page.refresh();assert.equal(reads.length,0);
 const releases=[];h.runtime.status=async(id,target)=>{reads.push([id,target]);await new Promise(resolve=>releases.push(resolve));return{id,target};};
 h.page.visible=true;h.page.contextChanged();assert.equal(reads.length,1);
 h.page.visible=false;h.page.contextChanged();releases.forEach(resolve=>resolve());await new Promise(setImmediate);
 assert.equal(h.page.states.length,0);assert.equal(h.page.loading,false);assert.equal(h.page.timer,-1);h.page.aboutToDisappear();
});

test('plugin mutations report busy immediately and clear it after failures',async()=>{
 const h=fixture();h.page.targetId='new';await h.page.refresh();let busy=false,release;
 h.page.onBusyChanged=value=>busy=value;
 h.runtime.install=async()=>{await new Promise(resolve=>release=resolve);throw Error('installation failed');};
 const install=h.page.install('web-access');assert.equal(busy,true);release();await install;
 assert.equal(busy,false);assert.equal(h.page.working,'');assert.equal(h.page.errorMessage('web-access'),'installation failed');assert.equal(h.page.errorMessage('agent-browser'),'');h.page.aboutToDisappear();
});


test('failed reads retry status without installing anything',async()=>{
 const h=fixture();h.page.targetId='new';const status=h.runtime.status;let fail=true;
 h.runtime.status=async(id,target)=>{if(fail&&id==='web-access')throw Error('download failed');return status(id,target);};
 await h.page.refresh();
 assert.equal(h.page.label('web-access'),zh('settings_could_not_read_232'));assert.equal(h.page.action('web-access'),zh('settings_retry_186'));
 assert.equal(h.page.errorMessage('web-access'),'download failed');assert.equal(h.page.canConfigure('web-access'),false);
 fail=false;await h.page.runAction('web-access');
 assert.equal(h.calls.length,0);assert.equal(h.page.errorMessage('web-access'),'');assert.equal(h.page.label('web-access'),'');
 assert.equal(h.page.action('web-access'),'');h.page.aboutToDisappear();
});

test('shared runtime read failures never show stale enabled states, and root restrictions do not block read retries',async()=>{
 const h=fixture('agent-browser');h.page.targetId='new';const status=h.runtime.status;let fail=false;
 h.runtime.status=async(id,target)=>{if(fail)throw Error('runtime unavailable');return{...await status(id,target),installed:true,enabled:true,rootUser:true,noSandbox:false};};
 await h.page.refresh();fail=true;await h.page.refresh();
 assert.equal(h.page.label('agent-browser'),zh('settings_could_not_read_232'));assert.equal(h.page.errorMessage('agent-browser'),'runtime unavailable');assert.equal(h.page.canRunAction('agent-browser'),true);
 fail=false;await h.page.runAction('agent-browser');
 assert.equal(h.calls.length,0);assert.equal(h.page.readFailures.length,0);assert.equal(h.page.label('agent-browser'),'');assert.equal(h.page.switchOn('agent-browser'),true);h.page.aboutToDisappear();
});

test('retrying a failed configuration retains its intent and never routes through installation',async()=>{
 const h=fixture('agent-browser');h.page.targetId='new';await h.page.refresh();let fail=true;const saves=[];
 h.runtime.save=async(...args)=>{saves.push(args);if(fail)throw Error('save failed');};
 await h.page.configure('agent-browser',false,true);
 assert.equal(h.page.label('agent-browser'),zh('settings_action_failed_411'));
 fail=false;await h.page.runAction('agent-browser');
 assert.equal(saves.length,2);assert.equal(saves[1][0],'agent-browser');assert.equal(saves[1][1],'new');
 assert.equal(saves[1][2].enabled,false);assert.equal(saves[1][2].noSandbox,true);
 assert.equal(h.calls.length,0);assert.equal(h.page.errorMessage('agent-browser'),'');h.page.aboutToDisappear();
});

test('late read failures cannot replace a newer service event or leak into another device',async()=>{
 const h=fixture();h.page.targetId='old';const releases=[];
 h.runtime.status=async(id,target)=>{if(target==='old'){await new Promise(resolve=>releases.push(resolve));throw Error('old failure');}return{id,revision:'1',installed:false,state:'not-installed'};};
 h.page.aboutToAppear();h.emit('old',{id:'web-access',revision:'2',installed:true,enabled:true,state:'ready',message:''});
 releases.splice(0).forEach(resolve=>resolve());await new Promise(setImmediate);
 assert.equal(h.page.switchOn('web-access'),true);assert.equal(h.page.errorMessage('web-access'),'');
 const pending=h.page.refresh();h.page.targetId='new';h.page.contextChanged();await new Promise(setImmediate);
 releases.splice(0).forEach(resolve=>resolve());await pending;
 assert.equal(h.page.readFailures.length,0);assert.ok(h.page.states.every(state=>state.revision==='1'));h.page.aboutToDisappear();
});

test('a switch change caused by a status read is not saved again', async () => {
  const h = fixture(); h.page.targetId = 'new'; await h.page.refresh();
  const saves = []; h.runtime.save = async (...args) => { saves.push(args); };
  h.page.states = [{ id: 'web-access', revision: '2', installed: true, enabled: true, state: 'ready', message: '' }];
  await h.page.toggle('web-access', true); assert.equal(saves.length, 0); assert.equal(h.calls.length, 0);
  await h.page.toggle('web-access', false); assert.equal(saves.length, 1); assert.equal(saves[0][2].enabled, false);
  h.page.aboutToDisappear();
});

test('a background status read keeps a known switch usable and only the first read blocks it', async () => {
  const h = fixture(); h.page.targetId = 'new';
  h.page.loading = true; assert.equal(h.page.canConfigure('web-access'), false);
  h.page.states = [{ id: 'web-access', revision: '2', installed: true, enabled: true, state: 'ready', message: '' }];
  assert.equal(h.page.canConfigure('web-access'), true); assert.equal(h.page.canToggle('web-access'), true);
  h.page.aboutToDisappear();
});
