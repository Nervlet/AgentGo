import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
const source = readFileSync(new URL('../../entry/src/main/ets/features/settings/components/CuratedPluginsPanel.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'CuratedPluginsPanel');
function fixture() {
  const calls = []; let release, listener;
  const result = { exports: {} }, runtime = { subscribe: callback => { listener = callback; return () => { listener = undefined; }; },
    status: async (id, target) => { if (target === 'old') await new Promise(resolve => release = resolve); return { id, revision: '1', installed: false, message: '', state: 'not-installed', target }; },
    install: async (...args) => calls.push(args) };
  runInNewContext(compiled, { exports: result.exports, setTimeout, clearTimeout,
    require(name) {
      if (name === '../../../core/application/ApplicationIntegrations') return { ApplicationIntegrations: {
        installPlugin: (...args) => runtime.install(...args), configurePlugin: (...args) => runtime.save(...args) } };
      assert.equal(name, '../../../core/application/PluginService');
      return { PluginService: { subscribe: runtime.subscribe, get: async (id, target) => ({ curated: await runtime.status(id, target) }) } };
    } });
  const page = new result.exports.CuratedPluginsPanel(); page.active = true;
  return { page, runtime, calls, emit: (target, curated) => listener?.({ targetId: target, curated }), unblock: () => release?.() };
}
test('selected host survives resizing; deleted hosts clear state and stale responses cannot replace the new target', async () => {
  const h = fixture(); h.page.targetId = 'new'; await h.page.refresh();
  for (const width of [320, 1200, 680, 320]) h.page.viewportWidth = width;
  assert.equal(h.page.targetId, 'new'); assert.equal(h.page.states.length, 2);
  // Hold both old-host reads, then switch to another host before they complete.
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
  h.page.states = [{ id: 'browser-use', state: 'waiting', message: '等待浏览器任务结束', blockingSessions: [blocker] }];
  h.page.onOpenTask = (...args) => opened.push(args);
  assert.equal(h.page.label('browser-use'), '等待任务');
  assert.equal(h.page.state('browser-use').message, '等待浏览器任务结束');
  assert.equal(h.page.blockerTitle(blocker), '手机上的浏览器任务');
  assert.equal(h.page.blockers('web-access').length, 0);
  h.page.openBlocker('phone-task'); assert.deepEqual(opened, [['selected-host', 'phone-task']]);
  h.page.states = []; h.page.openBlocker('phone-task'); assert.equal(opened.length, 1);
});

test('plugin labels and actions describe installation and enablement without versions', () => {
  const h = fixture();
  for (const [state, label, action] of [
    [{ installed: false, enabled: false, state: 'not-installed', message: '' }, '未安装', '安装并启用'],
    [{ installed: true, enabled: true, state: 'ready', message: '' }, '已启用', ''],
    [{ installed: true, enabled: false, state: 'disabled', message: '' }, '已停用', ''],
    [{ installed: true, enabled: true, state: 'installing', message: '正在安装依赖' }, '正在安装', ''],
    [{ installed: true, enabled: true, state: 'ready', message: '校验失败' }, '需要检查', '重试'],
    [{ installed: false, enabled: false, state: 'interrupted', message: '安装被中断' }, '安装被中断', '重试']
  ]) {
    h.page.states = [{ id: 'web-access', ...state }];
    assert.equal(h.page.label('web-access'), label); assert.equal(h.page.action('web-access'), action);
  }
});

test('curated page submits installation and sandbox settings through the shared application commands', async () => {
  const h = fixture(); h.page.targetId = 'new'; await h.page.refresh();
  await h.page.install('web-access'); await new Promise(setImmediate); assert.deepEqual(h.calls[0], ['web-access', 'new', '1']);
  h.runtime.save = async (...args) => { h.calls.push(args); };
  await h.page.configure('browser-use', false, true);
  assert.equal(h.calls[1][0], 'browser-use'); assert.equal(h.calls[1][1], 'new');
  assert.equal(h.calls[1][2].enabled, false); assert.equal(h.calls[1][2].noSandbox, true); assert.equal(h.calls[1][3], '1');
  h.page.aboutToDisappear();
});


test('hidden or local catalog contexts never fetch remote plugins and stale responses stay hidden',async()=>{
 const h=fixture(),reads=[];
 h.runtime.status=async(id,target)=>{reads.push([id,target]);return{id,target};};
 h.page.targetId='';h.page.contextChanged();await h.page.refresh();assert.equal(reads.length,0);
 h.page.targetId='remote';h.page.visible=false;h.page.contextChanged();await h.page.refresh();assert.equal(reads.length,0);
 const releases=[];h.runtime.status=async(id,target)=>{reads.push([id,target]);await new Promise(resolve=>releases.push(resolve));return{id,target};};
 h.page.visible=true;h.page.contextChanged();assert.equal(reads.length,2);
 h.page.visible=false;h.page.contextChanged();releases.forEach(resolve=>resolve());await new Promise(setImmediate);
 assert.equal(h.page.states.length,0);assert.equal(h.page.loading,false);assert.equal(h.page.timer,-1);h.page.aboutToDisappear();
});

test('plugin mutations report busy immediately and clear it after failures',async()=>{
 const h=fixture();h.page.targetId='new';await h.page.refresh();let busy=false,release;
 h.page.onBusyChanged=value=>busy=value;
 h.runtime.install=async()=>{await new Promise(resolve=>release=resolve);throw Error('installation failed');};
 const install=h.page.install('web-access');assert.equal(busy,true);release();await install;
 assert.equal(busy,false);assert.equal(h.page.working,'');assert.equal(h.page.errorMessage('web-access'),'installation failed');assert.equal(h.page.errorMessage('browser-use'),'');h.page.aboutToDisappear();
});


test('failed reads belong to their card and retry reads status without installing anything',async()=>{
 const h=fixture();h.page.targetId='new';const status=h.runtime.status;let fail=true;
 h.runtime.status=async(id,target)=>{if(fail&&id==='web-access')throw Error('download failed');return status(id,target);};
 await h.page.refresh();
 assert.equal(h.page.label('web-access'),'读取失败');assert.equal(h.page.action('web-access'),'重试');
 assert.equal(h.page.errorMessage('web-access'),'download failed');assert.equal(h.page.canConfigure('web-access'),false);
 assert.equal(h.page.label('browser-use'),'未安装');assert.equal(h.page.errorMessage('browser-use'),'');assert.equal(h.page.canConfigure('browser-use'),true);
 fail=false;await h.page.runAction('web-access');
 assert.equal(h.calls.length,0);assert.equal(h.page.errorMessage('web-access'),'');assert.equal(h.page.label('web-access'),'未安装');
 assert.equal(h.page.action('web-access'),'安装并启用');h.page.aboutToDisappear();
});

test('shared runtime read failures never show stale enabled states, and root restrictions do not block read retries',async()=>{
 const h=fixture();h.page.targetId='new';const status=h.runtime.status;let fail=false;
 h.runtime.status=async(id,target)=>{if(fail)throw Error('runtime unavailable');return{...await status(id,target),installed:true,enabled:true,rootUser:true,noSandbox:false};};
 await h.page.refresh();fail=true;await h.page.refresh();
 for(const id of ['web-access','browser-use']){
  assert.equal(h.page.label(id),'读取失败');assert.equal(h.page.errorMessage(id),'runtime unavailable');assert.equal(h.page.canRunAction(id),true);
 }
 fail=false;await h.page.runAction('browser-use');
 assert.equal(h.calls.length,0);assert.equal(h.page.readFailures.length,0);assert.equal(h.page.label('browser-use'),'已启用');h.page.aboutToDisappear();
});

test('retrying a failed configuration retains its intent and never routes through installation',async()=>{
 const h=fixture();h.page.targetId='new';await h.page.refresh();let fail=true;const saves=[];
 h.runtime.save=async(...args)=>{saves.push(args);if(fail)throw Error('save failed');};
 await h.page.configure('browser-use',false,true);
 assert.equal(h.page.label('browser-use'),'操作失败');assert.equal(h.page.errorMessage('web-access'),'');
 fail=false;await h.page.runAction('browser-use');
 assert.equal(saves.length,2);assert.equal(saves[1][0],'browser-use');assert.equal(saves[1][1],'new');
 assert.equal(saves[1][2].enabled,false);assert.equal(saves[1][2].noSandbox,true);
 assert.equal(h.calls.length,0);assert.equal(h.page.errorMessage('browser-use'),'');h.page.aboutToDisappear();
});

test('late read failures cannot replace a newer service event or leak into another device',async()=>{
 const h=fixture();h.page.targetId='old';const releases=[];
 h.runtime.status=async(id,target)=>{if(target==='old'){await new Promise(resolve=>releases.push(resolve));throw Error('old failure');}return{id,revision:'1',installed:false,state:'not-installed'};};
 h.page.aboutToAppear();h.emit('old',{id:'web-access',revision:'2',installed:true,enabled:true,state:'ready',message:''});
 releases.splice(0).forEach(resolve=>resolve());await new Promise(setImmediate);
 assert.equal(h.page.label('web-access'),'已启用');assert.equal(h.page.errorMessage('web-access'),'');assert.equal(h.page.label('browser-use'),'读取失败');
 const pending=h.page.refresh();h.page.targetId='new';h.page.contextChanged();await new Promise(setImmediate);
 releases.splice(0).forEach(resolve=>resolve());await pending;
 assert.equal(h.page.readFailures.length,0);assert.ok(h.page.states.every(state=>state.revision==='1'));h.page.aboutToDisappear();
});
