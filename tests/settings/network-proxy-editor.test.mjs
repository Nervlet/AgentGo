import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { models, harness as runtimeHarness, enabled } from '../helpers/network-proxy-harness.mjs';
const require=createRequire(import.meta.url);
const ts=require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js');
const source=readFileSync(new URL('../../entry/src/main/ets/features/settings/components/BuiltinPluginsPage.ets',import.meta.url),'utf8');
// Execute actual event handlers, leaving ArkUI rendering to device verification.
const logic=(source.slice(0,source.indexOf('  @Builder'))+'\n}')
 .replace(/@(StorageProp|Watch)\([^\r\n)]*\)[ \t]*/g,'')
 .replace(/@(Component|State|Prop)\b[ \t]*/g,'')
 .replace('export struct BuiltinPluginsPage','export class BuiltinPluginsPage');
const compiled=ts.transpileModule(logic,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020},reportDiagnostics:true});
assert.deepEqual(compiled.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error),[]);
const secretUrl='https://saved.example/config?token=private-secret';
function harness(initial={}) {
 const runtime=runtimeHarness(initial);
 let namingDisk;
 const {SessionNamingPreferences}=loadEts('entry/src/main/ets/core/application/SessionNamingPreferences.ets',{
  '../../features/settings/service/SettingsFile':{readSettingsFile:()=>namingDisk,writeSettingsFile:(_path,value)=>{namingDisk=value;}}
 });
 const {PluginService:service}=loadEts('entry/src/main/ets/core/application/PluginService.ets',{
  './SessionNamingPreferences':{SessionNamingPreferences},
  '../network/NetworkProxyRuntime':{NetworkProxyRuntime:runtime.runtime},'../network/NetworkProxyModels':models
 });
 service.initialize({filesDir:'/private'});service.setHosts([{id:'ssh-1',name:'Server',hostname:'host',port:22,username:'me'}]);
 const result={exports:{}};
 runInNewContext(compiled.outputText,{exports:result.exports,require(name){if(name==='../../../shared/model/EditorStatus')return loadEts('entry/src/main/ets/shared/model/EditorStatus.ets');assert.equal(name,'../../../core/application/PluginService');return{PluginService:service};}});
 const page=new result.exports.BuiltinPluginsPage();page.hosts=[{id:'ssh-1',name:'Server'}];
 return {page,service,runtime};
}

test('plugin catalog reads saved summaries without starting proxy or contacting SSH',async()=>{
 const h=harness();h.page.aboutToAppear();assert.equal(h.runtime.calls.length,0);assert.equal(h.runtime.remoteCalls.length,0);
 h.page.showNetwork=true;h.page.networkVisibilityChanged();await new Promise(setImmediate);
 assert.equal(h.page.loaded,true);assert.equal(h.page.editingSubscription,true);assert.equal(h.page.subscriptionConfigured,false);
 assert.equal(h.page.canSubmitSubscription(),false);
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
 const changed=await h.service.configure('network-proxy','local',{mode:'global'},'1');assert.equal(changed.applied,true);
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
 const h=harness({'ssh-1':enabled({subscriptionContent:'proxies: []',revision:1})});h.page.aboutToAppear();await h.page.loadTarget();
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
 page.leaveRequest=5;page.requestLeave();assert.equal(page.leaveConfirm,true);assert.deepEqual(allowed,[]);
 page.cancelLeave();assert.deepEqual(cancelled,[5]);await page.selectTarget(0);assert.equal(page.subscriptionUrl,'https://draft.example/private');
 page.leaveRequest=6;page.requestLeave();page.discardAndLeave();assert.deepEqual(allowed,[6]);assert.equal(page.editorStatus().dirty,false);
 assert.equal(page.subscriptionUrl,'');assert.equal(page.drafts.size,0);page.back();assert.equal(closed,1);
});
test('plugin saves block navigation while pending and catalog follows Agent mutations',async()=>{
 const {page,service}=harness({local:enabled({revision:1})});const cancelled=[];
 page.onLeaveCancelled=id=>cancelled.push(id);page.aboutToAppear();await page.loadTarget();await page.loadCatalog();
 assert.equal(page.catalogStatus(),'本机已开启');page.busy=true;page.tryLeave(8);assert.deepEqual(cancelled,[8]);assert.equal(page.leaveConfirm,false);
 page.busy=false;await service.setEnabled('network-proxy','local',false,'1');assert.equal(page.catalogStatus(),'本机已关闭');
 page.aboutToDisappear();
});

test('SSH editor reuses the local subscription without showing its secret or discarding typed drafts',async()=>{
 const h=harness({local:enabled({subscriptionUrl:secretUrl,selectedNode:'node-a',revision:3})});
 h.page.aboutToAppear();await h.page.loadCatalog();await h.page.selectTarget(1);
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


test('catalog switch changes only the phone and preserves SSH subscription drafts', async () => {
 const h=harness({local:enabled({revision:2}),'ssh-1':enabled({revision:5})});
 h.page.aboutToAppear();await h.page.loadCatalog();await h.page.selectTarget(1);
 h.page.editingSubscription=true;h.page.changeContent('unsaved SSH subscription');
 await h.page.changeCatalogProxy(false);
 assert.equal(h.runtime.disk.get('local').enabled,false);assert.equal(h.runtime.disk.get('local').revision,3);
 assert.equal(h.runtime.disk.get('ssh-1').enabled,true);assert.equal(h.runtime.disk.get('ssh-1').revision,5);
 assert.equal(h.page.targetId,'ssh-1');assert.equal(h.page.subscriptionContent,'unsaved SSH subscription');
 assert.equal(h.page.proxyEnabled,true);assert.equal(h.page.catalogStatus(),'本机已关闭');
 h.page.aboutToDisappear();
});

test('unconfigured proxy switches explain the prerequisite without issuing an enable request', async () => {
 const h=harness();h.page.aboutToAppear();await h.page.loadCatalog();
 assert.equal(h.page.canChangeCatalogProxy(),false);assert.match(h.page.catalogHint(),/请先添加订阅/);
 await h.page.changeCatalogProxy(true);assert.equal(h.runtime.calls.length,0);
 await h.page.loadTarget();assert.equal(h.page.canChangeEnabled(),false);assert.equal(h.page.displayState(),'未配置订阅');
 assert.match(h.page.connectionHint(),/请先添加订阅/);await h.page.changeEnabled(true);
 assert.equal(h.runtime.disk.has('local'),false);assert.equal(h.page.proxyEnabled,false);assert.equal(h.page.editingSubscription,true);
 h.page.aboutToDisappear();
});

test('catalog toggle failure leaves the saved setting and local drafts protected', async () => {
 const h=harness({local:enabled({enabled:false,revision:2})});h.page.aboutToAppear();await h.page.loadCatalog();
 h.runtime.startError=true;await h.page.changeCatalogProxy(true);
 assert.equal(h.runtime.disk.get('local').enabled,false);assert.equal(h.page.localProxy().config.enabled,false);
 assert.match(h.page.catalogError,/start failed/);assert.equal(h.page.catalogBusy,false);
 await h.page.loadTarget();h.page.editingSubscription=true;h.page.changeUrl('https://draft.example/config');
 assert.equal(h.page.canChangeCatalogProxy(),false);assert.equal(h.page.canChangeEnabled(),false);
 const calls=h.runtime.calls.length;await h.page.changeCatalogProxy(true);assert.equal(h.runtime.calls.length,calls);
 assert.equal(h.page.subscriptionUrl,'https://draft.example/config');h.page.aboutToDisappear();
});


test('a delayed catalog response cannot roll back a newer Agent configuration', async () => {
 const h=harness({local:enabled({revision:1})});h.page.aboutToAppear();await h.page.loadTarget();await h.page.loadCatalog();
 const setEnabled=h.service.setEnabled.bind(h.service);
 h.service.setEnabled=async (...args)=>{
  const result=await setEnabled(...args);
  await h.service.configure('network-proxy','local',{enabled:true},result.snapshot.revision);
  return result;
 };
 await h.page.changeCatalogProxy(false);
 assert.equal(h.page.localProxy().config.enabled,true);assert.equal(h.page.proxyEnabled,true);
 assert.equal(h.page.revision,'3');assert.equal(h.page.catalogBusy,false);h.page.aboutToDisappear();
});
