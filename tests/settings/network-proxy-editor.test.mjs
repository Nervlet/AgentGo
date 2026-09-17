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
 const {PluginService:service}=loadEts('entry/src/main/ets/core/application/PluginService.ets',{
  '../network/NetworkProxyRuntime':{NetworkProxyRuntime:runtime.runtime},'../network/NetworkProxyModels':models
 });
 service.initialize({filesDir:'/private'});service.setHosts([{id:'ssh-1',name:'Server',hostname:'host',port:22,username:'me'}]);
 const result={exports:{}};
 runInNewContext(compiled.outputText,{exports:result.exports,require(name){assert.equal(name,'../../../core/application/PluginService');return{PluginService:service};}});
 const page=new result.exports.BuiltinPluginsPage();page.hosts=[{id:'ssh-1',name:'Server'}];
 return {page,service,runtime};
}

test('plugin catalog defers configuration loading and SSH connections until detail opens',async()=>{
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
