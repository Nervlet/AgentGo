import { zh } from '../helpers/localization.mjs';
import { memorySettingsDrafts } from '../helpers/settings-drafts-harness.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { test } from 'node:test';
import { loadEts, settingsBackgroundResults } from '../helpers/ets-loader.mjs';
import { models, harness as runtimeHarness, enabled } from '../helpers/network-proxy-harness.mjs';
const source=readFileSync(new URL('../../entry/src/main/ets/features/settings/components/NetworkAccelerationPage.ets',import.meta.url),'utf8');
// Execute actual event handlers, leaving ArkUI rendering to device verification.
const compiled = compileArkUIController(source, 'NetworkAccelerationPage');
const secretUrl='https://saved.example/config?token=private-secret';
class PageScroller {
 offset=0;
 currentOffset(){return{yOffset:this.offset};}
 scrollTo({yOffset}){this.offset=yOffset;}
}
function harness(initial={}) {
 const drafts=memorySettingsDrafts();
 const runtime=runtimeHarness(initial);
 const timers=new Map();let nextTimer=0;
 const schedule=(fn,delay)=>{const id=++nextTimer;timers.set(id,setTimeout(()=>{timers.delete(id);fn();},delay));return id;};
 const cancel=id=>{clearTimeout(timers.get(id));timers.delete(id);};
 let namingDisk;
 const {SessionNamingPreferences}=loadEts('entry/src/main/ets/core/application/SessionNamingPreferences.ets',{
  '../storage/SettingsFile':{readSettingsFile:()=>namingDisk,writeSettingsFile:(_path,value)=>{namingDisk=value;}}
 });
 const {PluginService:service,PluginOperationError}=loadEts('entry/src/main/ets/core/application/PluginService.ets',{

  '../plugins/CuratedPluginRuntime':{CuratedPluginRuntime:{configure(){},setHosts(){},subscribe:()=>()=>{}}},
  '../plugins/CuratedPluginModels':{isCuratedPlugin:id=>['web-access','agent-browser'].includes(id)},
  './SessionNamingPreferences':{SessionNamingPreferences},
  '../network/NetworkProxyRuntime':{NetworkProxyRuntime:runtime.runtime},'../network/NetworkProxyModels':models
 });
 service.initialize({filesDir:'/private'});service.setHosts([{id:'ssh-1',name:'Server',hostname:'host',port:22,username:'me'}]);
 const result={exports:{}};
 runEts(compiled,{exports:result.exports,Scroller:PageScroller,setTimeout:schedule,clearTimeout:cancel,require(name){if(name==='../../../core/network/NetworkProxyRuntime')return{NetworkProxyRuntime:runtime.runtime};if(name==='../../../core/storage/SettingsDrafts')return{SettingsDrafts:drafts};if(name==='../../../shared/model/EditorStatus')return loadEts('entry/src/main/ets/shared/model/EditorStatus.ets');assert.equal(name,'../../../core/application/PluginService');return{PluginService:service,PluginOperationError};}});
 const page=new result.exports.NetworkAccelerationPage();page.hosts=[{id:'ssh-1',name:'Server'}];
 return {page,service,runtime,drafts};
}

const tick=()=>new Promise(setImmediate);

test('folding preserves scroll positions and temporary layout resets cannot replace saved offsets',async()=>{
 const h=harness(),page=h.page;
 page.pageScroller.offset=148;page.recordPageScroll();
 page.viewportWidth=320;page.viewportChanged();page.pageSizeChanged({width:320,height:600});
 page.pageScroller.offset=0;page.recordPageScroll();
 page.viewportWidth=680;page.viewportChanged();page.pageSizeChanged({width:680,height:600});
 await new Promise(resolve=>setTimeout(resolve,60));
 assert.equal(page.pageScroller.offset,148);
 page.pageScroller.offset=96;page.recordPageScroll();
 page.viewportChanged();page.pageSizeChanged({width:680,height:600});
 assert.equal(page.scrollTimer,-1);
 await new Promise(resolve=>setTimeout(resolve,60));
 assert.equal(page.pageScroller.offset,96);
 page.pageScroller.offset=0;page.restorePageScroll();page.aboutToDisappear();
 await new Promise(resolve=>setTimeout(resolve,60));
 assert.equal(page.pageScroller.offset,0);assert.equal(page.scrollTimer,-1);
});

test('removing the selected connection returns to 本机 and never moves its draft to another device', async () => {
 const { page, service, drafts } = harness();
 await page.loadTarget(); page.changeUrl('local draft');
 await page.selectTarget(1); page.changeUrl('unsaved removed host');
 const removedDraft = page.draftKey();
 page.hosts = [{ ...page.hosts[0], removed: true }]; service.setHosts(page.hosts);
 page.hostsChanged(); await tick();
 assert.equal(page.targetId, 'local'); assert.equal(page.targetIndex(), 0);
 assert.deepEqual([...page.targetOptions()], ['本机']);
 assert.equal(page.loaded, true); assert.equal(page.loading, false); assert.equal(page.error, '');
 assert.equal(page.subscriptionUrl, 'local draft');
 assert.equal(drafts.read(removedDraft).subscriptionUrl, 'unsaved removed host');
 assert.equal(drafts.get('proxy/target'), 'local'); assert.equal(drafts.get('proxy/target-key'), 'local');
 page.aboutToDisappear();
});

test('opening with a deleted saved selection reads 本机 even if the old device had no draft', async () => {
 const { page, service, drafts } = harness();
 await page.selectTarget(1); page.aboutToDisappear();
 assert.equal(drafts.get('proxy/target'), 'ssh-1'); assert.equal(drafts.keys('proxy/draft/').length, 0);
 const resumed = new page.constructor(); service.setHosts([]);
 const get = service.get.bind(service), read = [];
 service.get = async (...args) => { read.push(args[1]); throw new Error('local read failed'); };
 resumed.aboutToAppear(); await tick();
 assert.equal(resumed.targetId, 'local'); assert.deepEqual([...resumed.targetOptions()], ['本机']);
 assert.deepEqual(read, ['local']); assert.equal(resumed.loading, false); assert.equal(resumed.error, 'local read failed');
 assert.equal(drafts.get('proxy/target'), 'local');
 service.get = get; await resumed.loadTarget(); assert.equal(resumed.loaded, true);
 resumed.aboutToDisappear();
});

test('a changed SSH identity remains selectable but no longer owns the previous subscription draft', async () => {
 const { page, service, drafts } = harness();
 await page.selectTarget(1); page.changeUrl('old-identity draft'); const oldKey = page.draftKey();
 page.hosts = [{ ...page.hosts[0], hostname: 'new-host' }]; service.setHosts(page.hosts);
 page.hostsChanged(); await tick();
 assert.equal(page.targetId, 'local'); assert.deepEqual([...page.targetOptions()], ['本机', 'Server']);
 assert.equal(page.editorStatus().dirty, false);
 await page.selectTarget(1);
 assert.notEqual(page.draftKey(), oldKey); assert.equal(page.subscriptionUrl, '');
 assert.equal(drafts.read(oldKey).subscriptionUrl, 'old-identity draft');
 page.aboutToDisappear();
});

test('an in-flight read for a removed connection cannot replace the new local selection', async () => {
 const { page, service } = harness({ 'ssh-1': enabled({ revision: 9 }) });
 const get = service.get.bind(service); let release, signal;
 const entered = new Promise(resolve => { signal = resolve; });
 service.get = async (...args) => {
  const snapshot = await get(...args);
  if (args[1] === 'ssh-1') await new Promise(resolve => { release = resolve; signal(); });
  return snapshot;
 };
 const pending = page.selectTarget(1); await entered;
 page.hosts = []; service.setHosts([]); page.hostsChanged(); await tick();
 assert.equal(page.targetId, 'local'); assert.equal(page.loaded, true);
 release(); await pending;
 assert.equal(page.latestSnapshot.targetId, 'local'); assert.equal(page.revision, '0');
 assert.equal(page.error, ''); assert.equal(page.loading, false);
 page.aboutToDisappear();
});

test('a failed remote toggle does not change the local switch while the fallback is loading', async () => {
 const { page, service } = harness({ 'ssh-1': enabled({ revision: 4 }) });
 await page.selectTarget(1);
 let failWrite, finishRead;
 service.setEnabled = async () => await new Promise((_resolve, reject) => { failWrite = reject; });
 const write = page.changeEnabled(false);
 assert.equal(page.busy, true);
 const get = service.get.bind(service);
 service.get = async (...args) => {
  if (args[1] === 'local' && !args[2]) await new Promise(resolve => { finishRead = resolve; });
  return get(...args);
 };
 page.hosts = []; service.setHosts([]); page.hostsChanged();
 assert.equal(page.targetId, 'local'); assert.equal(page.busy, false); assert.equal(page.loading, true);
 failWrite(new Error('remote no longer available')); await write;
 assert.equal(page.proxyEnabled, false); assert.equal(page.error, '');
 finishRead(); await tick(); assert.equal(page.loaded, true);
 page.aboutToDisappear();
});

test('opening the page reads saved settings without starting proxy or contacting SSH',async()=>{
 const h=harness();h.page.aboutToAppear();await tick();assert.equal(h.runtime.calls.length,0);assert.equal(h.runtime.remoteCalls.length,0);
 assert.equal(h.page.loaded,true);assert.equal(h.page.editingSubscription,true);assert.equal(h.page.subscriptionConfigured,false);
 assert.equal(h.page.canSubmitSubscription(),false);
});
test('saved subscription preview is read-only and cannot populate or serialize the replacement draft', async () => {
 const {page,runtime,drafts}=harness({local:enabled({subscriptionUrl:secretUrl})});await page.loadTarget();
 const before=JSON.stringify(drafts.snapshot());const value=await page.readSavedSubscription();
 assert.equal(value,secretUrl);assert.equal(page.subscriptionUrl,'');assert.equal(page.subscriptionContent,'');assert.equal(page.dirty(),false);
 assert.match(source, /allowLinkCopy: this\.source === 'url' && this\.latestSnapshot\?\.config\.hasSubscriptionUrl === true/);
 page.keepDraft();assert.equal(JSON.stringify(drafts.snapshot()).includes(secretUrl),false);assert.equal(JSON.stringify(drafts.snapshot()),before);
 page.revision='outdated';await assert.rejects(page.readSavedSubscription(),/配置已变更/);
});

test('first subscription saves and enables through the business service and clears secret inputs',async()=>{
 const h=harness();h.page.aboutToAppear();await h.page.loadTarget();h.page.changeUrl(secretUrl);await h.page.saveSubscription();
 assert.equal(h.runtime.disk.get('local').enabled,true);assert.equal(h.runtime.disk.get('local').subscriptionUrl,secretUrl);
 assert.equal(h.page.proxyEnabled,true);assert.equal(h.page.editingSubscription,false);assert.equal(h.page.subscriptionConfigured,true);
 assert.equal(h.page.subscriptionUrl,'');assert.equal(h.page.subscriptionContent,'');assert.equal(h.page.revision,'1');
 await h.page.changeEnabled(false);assert.equal(h.runtime.disk.get('local').enabled,false);assert.equal(h.page.revision,'2');
 assert.equal(h.runtime.disk.get('local').subscriptionUrl,secretUrl);
 h.runtime.startError=true;await h.page.changeEnabled(true);assert.equal(h.page.proxyEnabled,false);assert.equal(h.page.revision,'2');assert.match(h.page.error,/start failed/);
});
test('failed first connection preserves the typed subscription without falsely marking it saved',async()=>{
 const h=harness();await h.page.loadTarget();h.page.changeUrl(secretUrl);h.runtime.startError=true;await h.page.saveSubscription();
 assert.equal(h.page.proxyEnabled,false);assert.equal(h.page.subscriptionConfigured,false);assert.equal(h.page.editingSubscription,true);
 assert.equal(h.page.subscriptionUrl,secretUrl);assert.equal(h.page.canSubmitSubscription(),true);assert.equal(h.page.revision,'0');
});
test('canceling replacement never reveals saved secrets and failed policy change keeps the stored policy',async()=>{
 const h=harness({local:enabled({subscriptionUrl:secretUrl,selectedNode:'node-a',revision:3})});await h.page.loadTarget();
 assert.equal(h.page.subscriptionUrl,'');assert.equal(h.page.subscriptionConfigured,true);
 h.page.editingSubscription=true;h.page.changeUrl('https://draft.example/config');h.page.cancelSubscription();
 assert.equal(h.page.subscriptionUrl,'');assert.equal(h.page.selectedNode,'node-a');assert.equal(h.page.editingSubscription,false);
 h.runtime.startError=true;await h.page.changeMode(1);assert.equal(h.page.mode,'rule');assert.equal(h.page.revision,'3');
});
test('Agent mutations immediately refresh enabled state, mode, nodes and revision in an idle editor',async()=>{
 const h=harness({local:enabled({revision:1})});h.page.aboutToAppear();await h.page.loadTarget();
 const changed=await h.service.configure('network-proxy','local',{mode:'global'},'1');assert.equal(changed.snapshot.config.mode,'global');
 assert.equal(h.page.mode,'global');assert.equal(h.page.revision,'2');
 await h.service.selectNode('network-proxy','local','node-b','2');assert.equal(h.page.selectedNode,'node-b');assert.equal(h.page.currentStatus.node,'node-b');
 await h.service.setEnabled('network-proxy','local',false,'3');assert.equal(h.page.proxyEnabled,false);assert.equal(h.page.revision,'4');
 h.page.aboutToDisappear();await h.service.setEnabled('network-proxy','local',true,'4');assert.equal(h.page.proxyEnabled,false);
});
test('external mutations preserve in-progress subscription drafts and require an explicit reload before saving',async()=>{
 const h=harness({local:enabled({subscriptionUrl:secretUrl,revision:4})});h.page.aboutToAppear();await h.page.loadTarget();
 h.page.editingSubscription=true;h.page.changeUrl('https://unsaved.example/config');
 await h.service.configure('network-proxy','local',{mode:'global',enabled:false},'4');
 assert.equal(h.page.subscriptionUrl,'https://unsaved.example/config');assert.equal(h.page.externalChanged,true);
 assert.equal(h.page.mode,'global');assert.equal(h.page.proxyEnabled,false);assert.equal(h.page.revision,'4');assert.equal(h.page.canSubmitSubscription(),false);
 await h.page.saveSubscription();assert.equal(h.runtime.disk.get('local').subscriptionUrl,secretUrl);
 await h.page.reloadLatest();assert.equal(h.page.subscriptionUrl,'');assert.equal(h.page.externalChanged,false);assert.equal(h.page.revision,'5');
});
test('independent machine drafts survive navigation and offscreen Agent changes are flagged on return',async()=>{
 const h=harness({'ssh-1':enabled({subscriptionContent:'proxies: []',revision:1})});h.page.aboutToAppear();h.page.showNetwork=true;await h.page.loadTarget();
 h.page.changeUrl('https://local-draft.example/config');await h.page.selectTarget(1);
 assert.equal(h.page.targetId,'ssh-1');assert.equal(h.page.subscriptionConfigured,true);assert.equal(h.page.editingSubscription,false);
 h.page.editingSubscription=true;h.page.changeContent('unsaved yaml');await h.page.selectTarget(0);
 assert.equal(h.page.subscriptionUrl,'https://local-draft.example/config');assert.equal(h.page.editingSubscription,true);
 await h.service.configure('network-proxy','ssh-1',{mode:'global'},'1');await h.page.selectTarget(1);
 assert.equal(h.page.subscriptionContent,'unsaved yaml');assert.equal(h.page.editingSubscription,true);assert.equal(h.page.mode,'global');
 assert.equal(h.page.externalChanged,true);assert.equal(h.page.revision,'1');
});

test('leaving settings protects every machine draft and ignores layout changes', async () => {
 const {page}=harness(); const allowed=[],cancelled=[];let closed=0;
 page.onLeaveAllowed=id=>allowed.push(id);page.onLeaveCancelled=id=>cancelled.push(id);page.onClose=()=>closed++;
 await page.loadTarget();page.changeUrl('https://draft.example/private');await page.selectTarget(1);
 assert.equal(page.dirty(),false);assert.equal(page.editorStatus().dirty,true);
 for(const width of [390,940,390]){page.viewportWidth=width;assert.equal(page.editorStatus().dirty,true);}
 page.leaveRequest=5;page.requestLeave();assert.deepEqual(allowed,[5]);
 assert.deepEqual(cancelled,[]);await page.selectTarget(0);assert.equal(page.subscriptionUrl,'https://draft.example/private');
 page.leaveRequest=6;page.requestLeave();assert.deepEqual(allowed,[5,6]);assert.equal(page.editorStatus().dirty,true);
 assert.equal(page.subscriptionUrl,'https://draft.example/private');page.back();assert.equal(closed,1);
});
test('pending saves never block leaving and the page follows Agent mutations',async()=>{
 const {page,service}=harness({local:enabled({revision:1})});const cancelled=[],allowed=[];
 page.onLeaveCancelled=id=>cancelled.push(id);page.onLeaveAllowed=id=>allowed.push(id);page.aboutToAppear();await page.loadTarget();
 assert.equal(page.displayState(),zh('settings_enabled_235'));page.busy=true;page.tryLeave(8);assert.deepEqual(cancelled,[]);assert.deepEqual(allowed,[8]);
 page.busy=false;await service.setEnabled('network-proxy','local',false,'1');assert.equal(page.displayState(),zh('settings_off_236'));
 page.aboutToDisappear();
});

test('SSH editor reuses the local subscription without showing its secret or discarding typed drafts',async()=>{
 const h=harness({local:enabled({subscriptionUrl:secretUrl,selectedNode:'node-a',revision:3})});
 h.page.aboutToAppear();await tick();await h.page.selectTarget(1);
 assert.equal(h.page.canReuseLocalSubscription(),true);
 h.page.changeUrl('https://draft.example/config');await h.page.reuseLocalSubscription();
 assert.equal(h.runtime.remoteCalls.filter(c=>c.method!=='plugins.status').length,0);assert.equal(h.page.subscriptionUrl,'https://draft.example/config');
 h.page.changeUrl('');await h.page.reuseLocalSubscription();
 assert.equal(h.runtime.disk.get('ssh-1').subscriptionUrl,secretUrl);
 assert.equal(h.page.proxyEnabled,true);assert.equal(h.page.editingSubscription,false);
 assert.equal(h.page.subscriptionUrl,'');assert.equal(h.page.subscriptionContent,'');
 assert.equal(h.runtime.disk.get('local').revision,3);
});

test('device-specific proxy switches preserve another draft and summarize only the selected target', async () => {
 const h=harness({local:enabled({revision:2}),'ssh-1':enabled({revision:5})});
 h.page.aboutToAppear();await tick();
 assert.equal(h.page.displayState(),zh('settings_enabled_235'));
 await h.page.selectTarget(1);h.page.editingSubscription=true;h.page.changeContent('unsaved SSH subscription');
 await h.page.selectTarget(0);await h.page.changeEnabled(false);
 assert.equal(h.runtime.disk.get('local').enabled,false);assert.equal(h.runtime.disk.get('local').revision,3);
 assert.equal(h.runtime.disk.get('ssh-1').enabled,true);assert.equal(h.runtime.disk.get('ssh-1').revision,5);
 assert.equal(h.page.displayState(),zh('settings_off_236'));
 await h.page.selectTarget(1);
 assert.equal(h.page.targetId,'ssh-1');assert.equal(h.page.subscriptionContent,'unsaved SSH subscription');assert.equal(h.page.proxyEnabled,true);
 h.page.aboutToDisappear();
});

test('unconfigured device proxy switches explain the prerequisite without issuing an enable request', async () => {
 const h=harness();h.page.aboutToAppear();await tick();assert.equal(h.runtime.calls.length,0);
 await h.page.loadTarget();assert.equal(h.page.canChangeEnabled(),false);assert.equal(h.page.displayState(),zh('settings_no_subscription_configured_260'));
 assert.match(h.page.connectionHint(),/请先添加订阅/);await h.page.changeEnabled(true);
 assert.equal(h.runtime.disk.has('local'),false);assert.equal(h.page.proxyEnabled,false);assert.equal(h.page.editingSubscription,true);
 h.page.aboutToDisappear();
});

test('reading status never locks the page and a slow read gives up with a retry', async () => {
 const h=harness({local:enabled({revision:1})});const get=h.service.get.bind(h.service);let release;
 h.service.get=async(...args)=>{if(args[2]){await new Promise(resolve=>release=resolve);}return get(...args);};
 h.page.aboutToAppear();await tick();
 assert.equal(h.page.loaded,true);assert.equal(h.page.loading,true);assert.equal(h.page.busy,false);assert.equal(h.page.editorStatus().busy,false);
 assert.equal(h.page.canChangeEnabled(),true);release();await tick();await tick();assert.equal(h.page.loading,false);h.page.aboutToDisappear();
});

test('the switch moves at once and returns after a failure; leaving reports the result', async () => {
 const h=harness({local:enabled({enabled:false,revision:2})});h.page.aboutToAppear();await h.page.loadTarget();
 h.runtime.startError=true;const pending=h.page.changeEnabled(true);assert.equal(h.page.proxyEnabled,true);await pending;assert.equal(h.page.proxyEnabled,false);
 h.runtime.startError=false;settingsBackgroundResults.values.length=0;
 const leaving=h.page.changeEnabled(true);h.page.tryLeave(1);h.page.aboutToDisappear();await leaving;
 assert.equal(h.runtime.disk.get('local').enabled,true);assert.deepEqual(settingsBackgroundResults.values,['网络加速 已保存']);
});

test('device toggle failure leaves the saved setting and local drafts protected', async () => {
 const h=harness({local:enabled({enabled:false,revision:2})});h.page.aboutToAppear();await h.page.loadTarget();
 h.runtime.startError=true;await h.page.changeEnabled(true);
 assert.equal(h.runtime.disk.get('local').enabled,false);assert.equal(h.page.proxyEnabled,false);
 assert.match(h.page.error,/start failed/);assert.equal(h.page.busy,false);
 h.page.editingSubscription=true;h.page.changeUrl('https://draft.example/config');
 assert.equal(h.page.canChangeEnabled(),false);
 const calls=h.runtime.calls.length;await h.page.changeEnabled(true);assert.equal(h.runtime.calls.length,calls);
 assert.equal(h.page.subscriptionUrl,'https://draft.example/config');h.page.aboutToDisappear();
});

test('a delayed local summary read cannot roll back a newer Agent configuration', async () => {
 const h=harness({local:enabled({revision:1,subscriptionUrl:secretUrl})});h.page.aboutToAppear();await h.page.loadTarget();
 const get=h.service.get.bind(h.service);let release,started;
 const entered=new Promise(resolve=>started=resolve),hold=new Promise(resolve=>release=resolve);
 h.service.get=async(plugin,target,...args)=>{
  const value=await get(plugin,target,...args);
  if(plugin==='network-proxy'&&target==='local'){started();await hold;}
  return value;
 };
 const pending=h.page.loadLocalSummary();await entered;
 await h.service.setEnabled('network-proxy','local',false,'1');
 await h.service.configure('network-proxy','local',{enabled:true},'2');
 release();await pending;
 assert.equal(h.page.localSummary.revision,'3');assert.equal(h.page.proxyEnabled,true);
 assert.equal(h.page.revision,'3');h.page.aboutToDisappear();
});

test('scroll positions are kept per device',async()=>{
 const {page}=harness();page.pageScroller.offset=112;page.recordPageScroll();await page.selectTarget(1);
 await new Promise(resolve=>setTimeout(resolve,60));assert.equal(page.pageScroller.offset,0);
 page.pageScroller.offset=210;page.recordPageScroll();await page.selectTarget(0);
 await new Promise(resolve=>setTimeout(resolve,60));assert.equal(page.pageScroller.offset,112);
 await page.selectTarget(1);await new Promise(resolve=>setTimeout(resolve,60));assert.equal(page.pageScroller.offset,210);
 page.aboutToDisappear();
});

test('proxy subscription drafts restore after disposal without applying the subscription',async()=>{
 const h=harness({local:enabled({revision:1})});await h.page.loadTarget();h.page.editingSubscription=true;h.page.changeUrl('https://draft.test/?token=secret');
 h.page.tryLeave(1);h.page.aboutToDisappear();const resumed=new h.page.constructor();resumed.hosts=h.page.hosts;resumed.aboutToAppear();await tick();
 assert.equal(resumed.subscriptionUrl,'https://draft.test/?token=secret');assert.equal(resumed.revision,'1');
 assert.notEqual(h.runtime.disk.get('local').subscriptionUrl,resumed.subscriptionUrl);resumed.cancelSubscription();assert.equal(h.drafts.keys('proxy/draft/').length,0);resumed.aboutToDisappear();
});


test('subscription download choice survives drafts, device switches and failures and reaches import and refresh',async()=>{
 const h=harness({local:enabled({revision:1,subscriptionUrl:secretUrl})}),page=h.page;
 await page.loadTarget();page.editingSubscription=true;page.changeUrl('https://new.example/sub');page.changeSubscriptionDownloadMode(0);
 h.runtime.downloadError=Error('offline');await page.saveSubscription();
 assert.equal(page.subscriptionUrl,'https://new.example/sub');assert.equal(page.subscriptionDownloadMode,'direct');assert.equal(h.runtime.downloadRequests[0].proxy,'no-proxy');
 await page.selectTarget(1);assert.equal(page.subscriptionDownloadMode,'current');
 await page.selectTarget(0);assert.equal(page.subscriptionDownloadMode,'direct');assert.equal(page.subscriptionUrl,'https://new.example/sub');
 h.runtime.downloadError=undefined;await page.saveSubscription();
 assert.equal(page.subscriptionDownloadMode,'direct');assert.equal(h.runtime.disk.get('local').subscriptionUrl,'https://new.example/sub');
 await page.perform('update');assert.equal(h.runtime.downloadRequests.at(-1).proxy,'no-proxy');
 page.changeSubscriptionDownloadMode(1);await page.perform('update');assert.equal(h.runtime.downloadRequests.at(-1).proxy.url,'http://127.0.0.1:12345');
 page.aboutToDisappear();h.runtime.runtime.dispose();
});
