import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { cloudflareHarness } from '../helpers/cloudflare-harness.mjs';
const source=readFileSync(new URL('../../entry/src/main/ets/features/settings/components/CloudflarePluginPage.ets',import.meta.url),'utf8');
const code=compileArkUIController(source,'CloudflarePluginPage');
const configured={enabled:true,hostname:'ssh.example.com',clientId:'private-id',clientSecret:'private-secret',revision:2};
function setup(saved={'host-a':configured}){
 const h=cloudflareHarness(saved);h.runtime.setHosts([{id:'host-a'},{id:'host-b'}]);
 const result={exports:{}};runInNewContext(code,{exports:result.exports,require(name){if(name==='../../../core/application/ApplicationIntegrations')return{ApplicationIntegrations:{saveCloudflare:(id,patch,revision)=>h.runtime.configureHost(id,patch,Number(revision))}};assert.equal(name,'../../../core/cloudflare/CloudflareRuntime');return{CloudflareRuntime:h.runtime};}});
 const page=new result.exports.CloudflarePluginPage();page.hosts=[{id:'host-a',name:'A'},{id:'host-b',name:'B'}];page.active=true;
 return{page,...h};
}
test('Cloudflare form never prefills tokens and preserves drafts across targets and widths',async()=>{
 const h=setup();await h.page.select('host-a');assert.equal(h.page.clientId,'');assert.equal(h.page.clientSecret,'');
 h.page.clientId='new-id';h.page.clientSecret='new-secret';await h.page.select('host-b');
 for(const width of [320,960,390])h.page.viewportWidth=width;
 await h.page.select('host-a');assert.equal(h.page.clientId,'new-id');assert.equal(h.page.clientSecret,'new-secret');
 await h.page.save();assert.equal(h.disk.get('host-a').clientSecret,'new-secret');assert.equal(h.page.clientSecret,'');assert.equal(h.page.dirty(),false);
});
test('failed save retains inputs, blocks unsaved tests, and external edits demand re-read',async()=>{
 const h=setup();await h.page.select('host-a');h.page.clientId='draft-id';h.page.clientSecret='draft-secret';h.state.writeError=true;
 await h.page.save();assert.equal(h.page.clientSecret,'draft-secret');assert.ok(h.page.error);assert.equal(h.page.snapshot.revision,2);
 await h.page.test();assert.equal(h.state.tests,0);h.state.writeError=false;
 h.page.unsubscribe=h.service.subscribe((id,value)=>h.page.observe(id,value));
 await h.service.configure('host-a',{enabled:false},2);assert.equal(h.page.external,true);assert.equal(h.page.canSave(),false);
 await h.page.load();assert.equal(h.page.clientSecret,'');assert.equal(h.page.snapshot.revision,3);assert.equal(h.page.tunnelEnabled,false);
 await h.page.test();assert.equal(h.state.tests,1);assert.match(h.page.notice,/尚未验证 SSH/);h.page.aboutToDisappear();
});
test('unreadable config is not writable and clearing credentials needs an explicit disabled mutation',async()=>{
 const h=setup();h.state.corrupt=true;await h.page.select('host-a');assert.equal(h.page.snapshot,undefined);assert.equal(h.page.canSave(),false);
 h.state.corrupt=false;await h.page.load();await h.page.mutate({enabled:false,clearToken:true});
 assert.equal(h.disk.get('host-a').clientSecret,'');assert.equal(h.disk.get('host-a').enabled,false);
});
test('pending saves immediately block parent navigation, and a newer event cannot be rolled back by their result',async()=>{
 const h=setup();await h.page.select('host-a');h.page.clientId='replacement-id';h.page.clientSecret='replacement-secret';
 h.page.unsubscribe=h.service.subscribe((id,value)=>h.page.observe(id,value));
 let status,release;h.page.onEditorState=value=>status=value;const pause=new Promise(resolve=>release=resolve);
 const configure=h.runtime.configureHost;h.runtime.configureHost=async(...args)=>{await pause;const saved=await configure(...args);await h.service.configure('host-a',{enabled:false},saved.revision);return saved;};
 const saving=h.page.save();assert.equal(status.busy,true);await h.page.select('host-b');assert.equal(h.page.target,'host-a');
 release();await saving;assert.equal(status.busy,false);assert.equal(h.page.snapshot.revision,4);assert.equal(h.page.tunnelEnabled,false);assert.equal(h.page.dirty(),false);
 h.page.aboutToDisappear();
});
test('offscreen drafts participate in the parent leave guard, no secrets survive disposal',async()=>{
 const h=setup();await h.page.select('host-a');h.page.clientSecret='draft';h.page.clientId='draft';
 await h.page.select('host-b');let status;h.page.onEditorState=value=>status=value;h.page.report();assert.equal(status.dirty,true);
 h.page.aboutToDisappear();assert.equal(h.page.drafts.size,0);assert.equal(h.page.clientSecret,'');assert.equal(status.dirty,false);
});
