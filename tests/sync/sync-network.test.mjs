import assert from 'node:assert/strict';
import {test} from 'node:test';
import {harness,enabled,models} from '../helpers/network-proxy-harness.mjs';
const shared=c=>JSON.stringify({subscriptionUrl:c.subscriptionUrl,subscriptionContent:c.subscriptionUrl?'':c.subscriptionContent,mode:c.mode});

test('receiving a subscription preserves this device activation and current line, and downloads its own cache',async()=>{
 const initial=enabled({subscriptionUrl:'https://old.example/sub',subscriptionContent:'old cached config',selectedNode:'my-local-line'});
 const h=harness({local:initial});
 assert.equal(await h.runtime.applySynced('local',{subscriptionUrl:'https://new.example/sub',subscriptionContent:'',mode:'global'},shared(initial)),true);
 const saved=await h.runtime.load('local');assert.equal(saved.enabled,true);assert.equal(saved.selectedNode,'my-local-line');
 assert.equal(saved.subscriptionContent,'downloaded-yaml');assert.equal(saved.mode,'global');assert.equal(h.downloads,1);
 assert.equal(h.remoteCalls.length,0,'sync must never deploy or restart a remote service');
});

test('a failed subscription download keeps the existing configuration and line intact',async()=>{
 const initial=enabled({subscriptionUrl:'https://old.example/sub',subscriptionContent:'old cached config',selectedNode:'my-local-line'});
 const h=harness({local:initial});h.downloadError=Error('download failed');
 await assert.rejects(h.runtime.applySynced('local',{subscriptionUrl:'https://new.example/sub',subscriptionContent:'',mode:'global'},shared(initial)),/download failed/);
 const saved=await h.runtime.load('local');assert.equal(saved.subscriptionUrl,initial.subscriptionUrl);assert.equal(saved.mode,initial.mode);assert.equal(saved.selectedNode,initial.selectedNode);
});

test('an active local request defers imported network changes; new device configuration stays disabled',async()=>{
 const initial=enabled({selectedNode:'node-a'}),h=harness({local:initial});const lease=await h.runtime.acquireLocal();
 assert.equal(await h.runtime.applySynced('local',{subscriptionUrl:'',subscriptionContent:'new config',mode:'global'},shared(initial)),false);lease.release();
 const fresh=harness();assert.equal(await fresh.runtime.applySynced('local',{subscriptionUrl:'https://example/sub',subscriptionContent:'',mode:'rule'},''),true);
 assert.equal((await fresh.runtime.load('local')).enabled,false);assert.equal(fresh.downloads,0);assert.equal(fresh.calls.some(c=>c[0]==='apply'),false);
});

test('an incoming deletion cannot stop an enabled network configuration on another device',async()=>{
 const initial=enabled(),h=harness({local:initial});
 assert.equal(await h.runtime.applySynced('local',new models.NetworkProxyConfig(),shared(initial)),false);
 assert.equal((await h.runtime.load('local')).enabled,true);
});


test('revoking sensitive sync during subscription download preserves the current network configuration',async()=>{
 let authorized=true;const initial=enabled({subscriptionUrl:'https://old.example/sub',subscriptionContent:'old cached config'});
 const h=harness({local:initial},{downloaded:async()=>{authorized=false;}});
 await assert.rejects(h.runtime.applySynced('local',{subscriptionUrl:'https://new.example/sub',subscriptionContent:'',mode:'global'},
  shared(initial),()=>{if(!authorized)throw Error('SYNC_CANCELLED');}),/SYNC_CANCELLED/);
 assert.deepEqual(h.disk.get('local'),initial);
 assert.ok(h.calls.filter(c=>c[0]==='apply').every(c=>c[1].subscriptionUrl===initial.subscriptionUrl));assert.equal(h.downloads,1);
});
