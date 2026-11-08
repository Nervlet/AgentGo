import { memorySettingsDrafts } from '../helpers/settings-drafts-harness.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { models, harness as runtimeHarness, enabled } from '../helpers/network-proxy-harness.mjs';
const source=readFileSync(new URL('../../entry/src/main/ets/features/settings/components/BuiltinPluginsPage.ets',import.meta.url),'utf8');
// Execute actual event handlers, leaving ArkUI rendering to device verification.
const compiled = compileArkUIController(source, 'BuiltinPluginsPage');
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
  '../linux/LinuxSandboxRuntime':{LinuxSandboxRuntime:{configure(){},subscribe:()=>()=>{},view:()=>({enabled:true,revision:0,state:'idle',installed:false,activeJobs:0,message:''})}},
  '../plugins/CuratedPluginRuntime':{CuratedPluginRuntime:{configure(){},setHosts(){},subscribe:()=>()=>{}}},
  '../plugins/CuratedPluginModels':{isCuratedPlugin:id=>['web-access','browser-use'].includes(id)},
  './SessionNamingPreferences':{SessionNamingPreferences},
  '../network/NetworkProxyRuntime':{NetworkProxyRuntime:runtime.runtime},'../network/NetworkProxyModels':models
 });
 service.initialize({filesDir:'/private'});service.setHosts([{id:'ssh-1',name:'Server',hostname:'host',port:22,username:'me'}]);
 const result={exports:{}};
 runEts(compiled,{exports:result.exports,Scroller:PageScroller,setTimeout:schedule,clearTimeout:cancel,require(name){if(name==='../../../core/network/NetworkProxyRuntime')return{NetworkProxyRuntime:runtime.runtime};if(name==='../../../core/storage/SettingsDrafts')return{SettingsDrafts:drafts};if(name==='../../../shared/model/EditorStatus')return loadEts('entry/src/main/ets/shared/model/EditorStatus.ets');assert.equal(name,'../../../core/application/PluginService');return{PluginService:service,PluginOperationError};}});
 const page=new result.exports.BuiltinPluginsPage();page.hosts=[{id:'ssh-1',name:'Server'}];
 return {page,service,runtime,drafts};
}

const tick=()=>new Promise(setImmediate);

test('plugin details retain device, scroll and drafts across folding; back restores the catalog before leaving settings', async()=>{
 const {page}=harness();let closed=0;page.onClose=()=>closed++;
 await page.loadTarget();page.changeUrl('unsaved subscription');
 page.pageScroller.offset=120;page.recordPageScroll();page.openPlugin('local-linux');
 await new Promise(resolve=>setTimeout(resolve,60));
 assert.equal(page.pageTitle(),'本机 Linux');assert.equal(page.headerPlugin(),'local-linux');assert.equal(page.isCatalog(),false);
 page.pageScroller.offset=54;page.recordPageScroll();
 for(const width of [320,712,390]){page.viewportWidth=width;page.viewportChanged();}
 await new Promise(resolve=>setTimeout(resolve,60));
 assert.equal(page.pageScroller.offset,54);assert.equal(page.pluginDetail,'local-linux');assert.equal(page.targetId,'local');
 assert.equal(page.subscriptionUrl,'unsaved subscription');
 page.linuxBusy=true;page.back();assert.equal(page.pluginDetail,'local-linux');assert.equal(closed,0);
 page.linuxBusy=false;page.back();await new Promise(resolve=>setTimeout(resolve,60));
 assert.equal(page.isCatalog(),true);assert.equal(page.pageScroller.offset,120);assert.equal(closed,0);
 assert.equal(page.subscriptionUrl,'unsaved subscription');page.back();assert.equal(closed,1);
 page.aboutToDisappear();
});

test('opening a remote plugin is read only and pending operations block changes of detail', async()=>{
 const {page,runtime}=harness();await page.selectTarget(1);
 page.openPlugin('web-access');assert.equal(page.pageTitle(),'Web Access');assert.equal(page.headerPlugin(),'web-access');
 page.curatedBusy=true;page.openPlugin('browser-use');page.tryLeave(7);assert.equal(page.pluginDetail,'web-access');
 page.curatedBusy=false;page.back();assert.equal(page.isCatalog(),true);assert.equal(page.targetId,'ssh-1');
 assert.equal(runtime.calls.length,0);assert.equal(runtime.remoteCalls.length,0);page.aboutToDisappear();
});

test('folding preserves plugin scroll positions and temporary layout resets cannot replace saved offsets',async()=>{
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
 page.pageScroller.offset=148;page.recordPageScroll();
 page.showNetwork=true;page.restorePageScroll();
 await new Promise(resolve=>setTimeout(resolve,60));
 assert.equal(page.pageScroller.offset,0);
 page.pageScroller.offset=72;page.recordPageScroll();
 page.showNetwork=false;page.restorePageScroll();
 await new Promise(resolve=>setTimeout(resolve,60));
 assert.equal(page.pageScroller.offset,148);
 page.showNetwork=true;page.restorePageScroll();
 await new Promise(resolve=>setTimeout(resolve,60));
 assert.equal(page.pageScroller.offset,72);
 page.pageScroller.offset=0;page.restorePageScroll();page.aboutToDisappear();
 await new Promise(resolve=>setTimeout(resolve,60));
 assert.equal(page.pageScroller.offset,0);assert.equal(page.scrollTimer,-1);
});

test('catalog reads only the selected device and never connects SSH or exposes credentials',async()=>{
 const h=harness(), reads=[];
 h.page.hosts=[{id:'ssh-1',name:'A'},{id:'ssh-2',name:'B'},{id:'removed',removed:true}];
 h.service.setHosts(h.page.hosts);const get=h.service.get.bind(h.service);
 h.service.get=async(plugin,target,...args)=>{reads.push([plugin,target]);return get(plugin,target,...args);};
 h.page.aboutToAppear();await h.page.loadCatalog();
 assert.ok(reads.every(([,target])=>target==='local'));
 reads.length=0;await h.page.selectTarget(1);
 assert.ok(reads.every(([,target])=>target==='ssh-1'));assert.equal(h.page.targetLabel(),'A');
 assert.equal(h.page.loaded,false);
 assert.equal(h.runtime.calls.length,0);assert.equal(h.runtime.remoteCalls.length,0);
 h.page.aboutToDisappear();
});

test('selected-device read failures stay unknown without leaking into another device or its drafts',async()=>{
 const h=harness({local:enabled({revision:2})});
 h.page.hosts=[{id:'ssh-1',name:'A'},{id:'ssh-2',name:'B'}];h.service.setHosts(h.page.hosts);
 const get=h.service.get.bind(h.service);
 h.service.get=async(plugin,target,...args)=>{if(target==='ssh-2')throw Error('credential-private');return get(plugin,target,...args);};
 await h.page.loadTarget();h.page.changeUrl('draft subscription');
 await h.page.selectTarget(2);assert.equal(h.page.catalogStatus(),'读取失败');
 assert.equal(JSON.stringify(h.page).includes('credential-private'),false);
 await h.page.selectTarget(1);assert.equal(h.page.catalogStatus(),'待配置');
 for(const width of [320,680,1200,320])h.page.viewportWidth=width;
 await h.page.selectTarget(0);assert.equal(h.page.catalogStatus(),'已启用');assert.equal(h.page.subscriptionUrl,'draft subscription');
 let allowed=0;h.page.onLeaveAllowed=id=>allowed=id;h.page.tryLeave(12);assert.equal(allowed,12);
});



test('host removal preserves its draft and identity while invalidating pending catalog reads',async()=>{
 const h=harness();h.page.showNetwork=true;await h.page.selectTarget(1);
 h.page.changeUrl('unsaved removed host');
 const get=h.service.get.bind(h.service);let release,started;const entered=new Promise(resolve=>started=resolve),hold=new Promise(resolve=>release=resolve);
 h.service.get=async(...args)=>{const value=await get(...args);if(args[0]==='network-proxy'){started();await hold;}return value;};
 const loading=h.page.loadCatalog();await entered;h.page.hosts=[];h.service.setHosts([]);h.page.hostsChanged();await tick();
 release();await loading;assert.equal(h.page.catalogStatus(),'连接已移除');assert.equal(h.page.catalogStates.some(state=>state.targetId==='ssh-1'),false);
 assert.equal(h.page.targetId,'ssh-1');assert.equal(h.page.targetLabel(),'连接已移除');assert.equal(h.page.targetIndex(),1);
 assert.equal(h.page.subscriptionUrl,'unsaved removed host');assert.equal(h.page.canSubmitSubscription(),false);
 h.page.hosts=[{id:'ssh-1',name:'A'}];h.service.setHosts(h.page.hosts);
 let done;h.service.get=async()=>new Promise(resolve=>done=resolve);const pending=h.page.readCatalog('network-proxy','ssh-1',h.page.catalogRequest);
 h.page.aboutToDisappear();done(await get('network-proxy','ssh-1'));await pending;assert.equal(h.page.catalogStates.some(state=>state.targetId==='ssh-1'),false);
});

test('unreadable proxy summaries stay unknown without changing settings, and returning retries',async()=>{
 const h=harness({local:enabled({revision:2})});await h.page.loadCatalog();const get=h.service.get.bind(h.service);
 h.service.get=async(plugin,target,...args)=>{if(plugin==='network-proxy'&&target==='local')throw Error('private read error');return get(plugin,target,...args);};
 await h.page.loadCatalog();assert.equal(h.page.catalogStatus(),'读取失败');assert.equal(h.page.catalogTone(),'warning');
 assert.equal(h.runtime.disk.get('local').enabled,true);assert.equal(h.runtime.calls.length,0);
 h.service.get=get;h.page.showNetwork=false;h.page.networkVisibilityChanged();await tick();assert.equal(h.page.catalogStatus(),'已启用');
});

test('proxy failures stay visible during a retry',async()=>{
 const h=harness({'ssh-1':enabled({revision:2})});h.page.targetId='ssh-1';h.page.targetKey=h.page.deviceKey('ssh-1');const get=h.service.get.bind(h.service);
 h.service.get=async(plugin,...args)=>{if(plugin==='network-proxy')throw Error('unreadable');return get(plugin,...args);};
 await h.page.loadCatalog();assert.equal(h.page.catalogStatus(),'读取失败');
 let release;const hold=new Promise(resolve=>release=resolve);
 h.service.get=async(plugin,...args)=>{if(plugin==='network-proxy')await hold;return get(plugin,...args);};
 const retry=h.page.loadCatalog();await tick();
 assert.equal(h.page.catalogStatus(),'读取失败');release();await retry;assert.equal(h.page.catalogStatus(),'已启用');
});

test('naming read failures remain unknown and can be retried without changing the saved switch',async()=>{
 const h=harness(),get=h.service.get.bind(h.service);
 h.service.get=async(plugin,...args)=>{if(plugin==='session-naming')throw Error('read failed');return get(plugin,...args);};
 await h.page.loadNaming();assert.equal(h.page.namingLoaded,false);assert.ok(h.page.namingError);
 h.service.get=get;await h.page.loadNaming();assert.equal(h.page.namingLoaded,true);assert.equal(h.page.namingEnabled,true);assert.equal(h.page.namingError,'');
});

test('plugin catalog reads saved summaries without starting proxy or contacting SSH',async()=>{
 const h=harness();h.page.aboutToAppear();assert.equal(h.runtime.calls.length,0);assert.equal(h.runtime.remoteCalls.length,0);
 h.page.showNetwork=true;h.page.networkVisibilityChanged();await new Promise(setImmediate);
 assert.equal(h.page.loaded,true);assert.equal(h.page.editingSubscription,true);assert.equal(h.page.subscriptionConfigured,false);
 assert.equal(h.page.canSubmitSubscription(),false);
});
test('saved subscription preview is read-only and cannot populate or serialize the replacement draft', async () => {
 const {page,runtime,drafts}=harness({local:enabled({subscriptionUrl:secretUrl})});await page.loadTarget();
 const before=JSON.stringify(drafts.snapshot());const value=await page.readSavedSubscription();
 assert.equal(value,secretUrl);assert.equal(page.subscriptionUrl,'');assert.equal(page.subscriptionContent,'');assert.equal(page.dirty(),false);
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
 const {page}=harness(); page.showNetwork=true; const allowed=[],cancelled=[];let closed=0;
 page.onLeaveAllowed=id=>allowed.push(id);page.onLeaveCancelled=id=>cancelled.push(id);page.onClose=()=>closed++;
 await page.loadTarget();page.changeUrl('https://draft.example/private');await page.selectTarget(1);
 assert.equal(page.dirty(),false);assert.equal(page.editorStatus().dirty,true);
 for(const width of [390,940,390]){page.viewportWidth=width;assert.equal(page.editorStatus().dirty,true);}
 page.leaveRequest=5;page.requestLeave();assert.deepEqual(allowed,[5]);
 assert.deepEqual(cancelled,[]);await page.selectTarget(0);assert.equal(page.subscriptionUrl,'https://draft.example/private');
 page.leaveRequest=6;page.requestLeave();assert.deepEqual(allowed,[5,6]);assert.equal(page.editorStatus().dirty,true);
 assert.equal(page.subscriptionUrl,'https://draft.example/private');page.back();assert.equal(closed,1);
});
test('plugin saves block navigation while pending and catalog follows Agent mutations',async()=>{
 const {page,service}=harness({local:enabled({revision:1})});const cancelled=[];
 page.onLeaveCancelled=id=>cancelled.push(id);page.aboutToAppear();await page.loadTarget();await page.loadCatalog();
 assert.equal(page.catalogStatus(),'已启用');page.busy=true;page.tryLeave(8);assert.deepEqual(cancelled,[8]);
 page.busy=false;await service.setEnabled('network-proxy','local',false,'1');assert.equal(page.catalogStatus(),'已关闭');
 page.aboutToDisappear();
});

test('SSH editor reuses the local subscription without showing its secret or discarding typed drafts',async()=>{
 const h=harness({local:enabled({subscriptionUrl:secretUrl,selectedNode:'node-a',revision:3})});
 h.page.aboutToAppear();h.page.showNetwork=true;await h.page.loadCatalog();await h.page.selectTarget(1);
 assert.equal(h.page.canReuseLocalSubscription(),true);
 h.page.changeUrl('https://draft.example/config');await h.page.reuseLocalSubscription();
 assert.equal(h.runtime.remoteCalls.length,0);assert.equal(h.page.subscriptionUrl,'https://draft.example/config');
 h.page.changeUrl('');await h.page.reuseLocalSubscription();
 assert.equal(h.runtime.disk.get('ssh-1').subscriptionUrl,secretUrl);
 assert.equal(h.page.proxyEnabled,true);assert.equal(h.page.editingSubscription,false);
 assert.equal(h.page.subscriptionUrl,'');assert.equal(h.page.subscriptionContent,'');
 assert.equal(h.runtime.disk.get('local').revision,3);
});

 test('naming card reflects Agent changes and stays independent from unsaved proxy drafts',async()=>{
  const h=harness();h.page.aboutToAppear();await h.page.loadTarget();await h.page.loadNaming();h.page.changeUrl('https://draft.example/config');
  assert.equal(h.page.namingEnabled,true);await h.service.setEnabled('session-naming','local',false,'0');assert.equal(h.page.namingEnabled,false);assert.equal(h.page.subscriptionUrl,'https://draft.example/config');
  h.page.viewportWidth=320;assert.equal(h.page.namingEnabled,false);assert.equal(h.page.subscriptionUrl,'https://draft.example/config');
  await h.page.changeNaming(true);assert.equal((await h.service.get('session-naming','local')).config.enabled,true);assert.equal(h.page.subscriptionUrl,'https://draft.example/config');h.page.aboutToDisappear();
 });


test('device-specific proxy switches preserve another draft and summarize only the selected target', async () => {
 const h=harness({local:enabled({revision:2}),'ssh-1':enabled({revision:5})});
 h.page.aboutToAppear();h.page.showNetwork=true;await h.page.loadCatalog();
 assert.equal(h.page.catalogStatus(),'已启用');
 await h.page.selectTarget(1);h.page.editingSubscription=true;h.page.changeContent('unsaved SSH subscription');
 await h.page.selectTarget(0);await h.page.changeEnabled(false);
 assert.equal(h.runtime.disk.get('local').enabled,false);assert.equal(h.runtime.disk.get('local').revision,3);
 assert.equal(h.runtime.disk.get('ssh-1').enabled,true);assert.equal(h.runtime.disk.get('ssh-1').revision,5);
 assert.equal(h.page.catalogStatus(),'已关闭');
 await h.page.selectTarget(1);
 assert.equal(h.page.targetId,'ssh-1');assert.equal(h.page.subscriptionContent,'unsaved SSH subscription');assert.equal(h.page.proxyEnabled,true);
 h.page.aboutToDisappear();
});

test('unconfigured device proxy switches explain the prerequisite without issuing an enable request', async () => {
 const h=harness();h.page.aboutToAppear();await h.page.loadCatalog();
 assert.equal(h.page.catalogStatus(),'待配置');assert.equal(h.runtime.calls.length,0);
 await h.page.loadTarget();assert.equal(h.page.canChangeEnabled(),false);assert.equal(h.page.displayState(),'未配置订阅');
 assert.match(h.page.connectionHint(),/请先添加订阅/);await h.page.changeEnabled(true);
 assert.equal(h.runtime.disk.has('local'),false);assert.equal(h.page.proxyEnabled,false);assert.equal(h.page.editingSubscription,true);
 h.page.aboutToDisappear();
});

test('device toggle failure leaves the saved setting and local drafts protected', async () => {
 const h=harness({local:enabled({enabled:false,revision:2})});h.page.aboutToAppear();await h.page.loadCatalog();await h.page.loadTarget();
 h.runtime.startError=true;await h.page.changeEnabled(true);
 assert.equal(h.runtime.disk.get('local').enabled,false);assert.equal(h.page.proxyEnabled,false);
 assert.match(h.page.error,/start failed/);assert.equal(h.page.busy,false);
 h.page.editingSubscription=true;h.page.changeUrl('https://draft.example/config');
 assert.equal(h.page.canChangeEnabled(),false);
 const calls=h.runtime.calls.length;await h.page.changeEnabled(true);assert.equal(h.runtime.calls.length,calls);
 assert.equal(h.page.subscriptionUrl,'https://draft.example/config');h.page.aboutToDisappear();
});

test('a delayed proxy catalog read cannot roll back a newer Agent configuration', async () => {
 const h=harness({local:enabled({revision:1})});h.page.aboutToAppear();await h.page.loadTarget();await h.page.loadCatalog();
 const get=h.service.get.bind(h.service);let release,started;
 const entered=new Promise(resolve=>started=resolve),hold=new Promise(resolve=>release=resolve);
 h.service.get=async(plugin,target,...args)=>{
  const value=await get(plugin,target,...args);
  if(plugin==='network-proxy'&&target==='local'){started();await hold;}
  return value;
 };
 const pending=h.page.loadCatalog();await entered;
 await h.service.setEnabled('network-proxy','local',false,'1');
 await h.service.configure('network-proxy','local',{enabled:true},'2');
 release();await pending;
 assert.equal(h.page.catalogStatus(),'已启用');assert.equal(h.page.proxyEnabled,true);
 assert.equal(h.page.revision,'3');h.page.aboutToDisappear();
});


test('returning from details and leaving the catalog both retain drafts without confirmation',async()=>{
 const {page}=harness();let closed=0;page.onClose=()=>closed++;
 await page.loadTarget();page.showNetwork=true;page.changeUrl('draft');page.back();
 assert.equal(closed,1);assert.equal(page.subscriptionUrl,'draft');
 page.showNetwork=false;page.back();assert.equal(closed,2);assert.equal(page.subscriptionUrl,'draft');
 page.curatedBusy=true;await page.selectTarget(1);assert.equal(page.targetId,'local');
 page.tryLeave(8);assert.equal(page.editorStatus().busy,true);
});

test('scroll positions are kept per device and per detail route',async()=>{
 const {page}=harness();page.pageScroller.offset=112;page.recordPageScroll();await page.selectTarget(1);
 await new Promise(resolve=>setTimeout(resolve,60));assert.equal(page.pageScroller.offset,0);
 page.pageScroller.offset=210;page.recordPageScroll();await page.selectTarget(0);
 await new Promise(resolve=>setTimeout(resolve,60));assert.equal(page.pageScroller.offset,112);
 await page.selectTarget(1);await new Promise(resolve=>setTimeout(resolve,60));assert.equal(page.pageScroller.offset,210);
 page.aboutToDisappear();
});

test('proxy subscription drafts restore after disposal without applying the subscription',async()=>{
 const h=harness({local:enabled({revision:1})});await h.page.loadTarget();h.page.editingSubscription=true;h.page.changeUrl('https://draft.test/?token=secret');
 h.page.tryLeave(1);h.page.aboutToDisappear();const resumed=new h.page.constructor();resumed.hosts=h.page.hosts;resumed.aboutToAppear();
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
