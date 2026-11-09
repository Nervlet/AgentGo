import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts, runEts } from '../helpers/ets-loader.mjs';
import { models, harness as runtimeHarness } from '../helpers/network-proxy-harness.mjs';
const source=readFileSync(new URL('../../entry/src/main/ets/features/settings/components/SessionNamingSetting.ets',import.meta.url),'utf8');
const compiled=compileArkUIController(source,'SessionNamingSetting');
function harness(){
 let disk;
 const {SessionNamingPreferences}=loadEts('entry/src/main/ets/core/application/SessionNamingPreferences.ets',{
  '../storage/SettingsFile':{readSettingsFile:()=>disk,writeSettingsFile:(_path,value)=>{disk=value;}}
 });
 const {PluginService:service,PluginOperationError}=loadEts('entry/src/main/ets/core/application/PluginService.ets',{
  '../linux/LinuxSandboxRuntime':{LinuxSandboxRuntime:{configure(){},subscribe:()=>()=>{},view:()=>({enabled:true,revision:0,state:'idle',installed:false,activeJobs:0,message:''})}},
  '../plugins/CuratedPluginRuntime':{CuratedPluginRuntime:{configure(){},setHosts(){},subscribe:()=>()=>{}}},
  '../plugins/CuratedPluginModels':{isCuratedPlugin:id=>['web-access','browser-use'].includes(id)},
  './SessionNamingPreferences':{SessionNamingPreferences},
  '../network/NetworkProxyRuntime':{NetworkProxyRuntime:runtimeHarness().runtime},'../network/NetworkProxyModels':models
 });
 service.initialize({filesDir:'/private'});
 const result={exports:{}};
 runEts(compiled,{exports:result.exports,require(name){assert.equal(name,'../../../core/application/PluginService');return{PluginService:service,PluginOperationError};}});
 return {page:new result.exports.SessionNamingSetting(),service};
}
const tick=()=>new Promise(setImmediate);

test('automatic naming read failures stay unknown and can be retried without changing the saved switch',async()=>{
 const h=harness(),get=h.service.get.bind(h.service);h.page.active=true;
 h.service.get=async(plugin,...args)=>{if(plugin==='session-naming')throw Error('read failed');return get(plugin,...args);};
 await h.page.load();assert.equal(h.page.loaded,false);assert.ok(h.page.error);
 h.service.get=get;await h.page.load();assert.equal(h.page.loaded,true);assert.equal(h.page.namingEnabled,true);assert.equal(h.page.error,'');
});

test('automatic naming follows Agent changes and saves through the shared service',async()=>{
 const h=harness();h.page.aboutToAppear();await tick();
 assert.equal(h.page.namingEnabled,true);await h.service.setEnabled('session-naming','local',false,'0');assert.equal(h.page.namingEnabled,false);
 await h.page.change(true);assert.equal((await h.service.get('session-naming','local')).config.enabled,true);assert.equal(h.page.busy,false);
 h.page.aboutToDisappear();await h.service.setEnabled('session-naming','local',false,h.page.revision);assert.equal(h.page.namingEnabled,true);
});
