import {test} from 'node:test';
import assert from 'node:assert/strict';
import {models,harness,enabled} from '../helpers/network-proxy-harness.mjs';
const {NetworkProxyConfig,NetworkProxyStatus}=models;
test('proxy is opt-in and simultaneous model requests only start the cached core once',async()=>{
 const disabled=harness();const lease=await disabled.runtime.acquireLocal();assert.equal(lease.proxy,'no-proxy');assert.equal(disabled.calls.length,0);lease.release();disabled.runtime.dispose();
 const h=harness({local:enabled()});const leases=await Promise.all([h.runtime.acquireLocal(),h.runtime.acquireLocal()]);assert.equal(h.calls.length,1);assert.equal(leases[0].proxy.url,'http://127.0.0.1:12345');
 await assert.rejects(h.runtime.save('local',new NetworkProxyConfig()),/正在请求/);assert.equal(h.running,true);
 leases.forEach(l=>{l.release();l.release();});await h.runtime.save('local',new NetworkProxyConfig());assert.equal(h.running,false);h.runtime.dispose();
});
test('failed startup never falls back to direct requests; corrupted enabled cache needs explicit repair',async()=>{
 const h=harness({local:enabled()});h.startError=true;await assert.rejects(h.runtime.acquireLocal(),/start failed/);assert.equal(h.running,false);
 const missing=harness({local:enabled({subscriptionUrl:'https://sub.example/a',subscriptionContent:''})});await assert.rejects(missing.runtime.acquireLocal(),/缓存/);assert.equal(missing.downloads,0);
});
test('failed persisted save restores old live config; failed queue operation does not poison retry',async()=>{
 const h=harness({local:enabled()});await h.runtime.status('local');h.writeError=true;
 await assert.rejects(h.runtime.save('local',new NetworkProxyConfig()),/恢复原/);assert.equal(h.running,true);assert.equal((await h.runtime.load('local')).enabled,true);
 h.writeError=false;await h.runtime.save('local',new NetworkProxyConfig());assert.equal(h.running,false);
});
test('local and SSH configurations remain independent and subscriptions are cached for offline restart',async()=>{
 const h=harness();await h.runtime.save('ssh-1',enabled({subscriptionUrl:'https://sub.example/token',subscriptionContent:''}));
 assert.equal(h.downloads,1);assert.equal(h.calls.length,0);assert.equal(h.remoteCalls[0].params.config.subscriptionContent,'downloaded-yaml');
 assert.equal((await h.runtime.load('local')).enabled,false);assert.equal((await h.runtime.load('ssh-1')).enabled,true);
 await h.runtime.save('ssh-1',enabled({subscriptionUrl:'https://sub.example/token',subscriptionContent:'',mode:'global'}));assert.equal(h.downloads,1);
 await h.runtime.update('ssh-1');assert.equal(h.downloads,2);
});
test('node switches respect the local model lease and roll back when persistence fails',async()=>{
 const h=harness({local:enabled()});const lease=await h.runtime.acquireLocal();
 await assert.rejects(h.runtime.selectNode('local','node-b'),error=>error.code==='LOCAL_PROXY_BUSY');assert.equal(h.chosen,'node-a');
 lease.release();await h.runtime.selectNode('local','node-b');assert.equal(h.chosen,'node-b');
 h.writeError=true;await assert.rejects(h.runtime.selectNode('local','node-a'),/保存失败/);assert.equal(h.chosen,'node-b');
});
test('remote public status maps without leaking proxy credentials, and disposal rejects new requests',async()=>{
 const h=harness({'ssh-1':enabled()});const observed=[];const off=h.runtime.subscribe((t,s)=>observed.push([t,s.state]));
 const status=await h.runtime.status('ssh-1');assert.equal(status.state,'running');assert.equal(status.updatedAt,123);assert.equal(status.nodes[0].delay,-1);assert.equal(observed.length,1);off();
 await h.runtime.status('ssh-1');assert.equal(observed.length,1);h.runtime.dispose();assert.throws(()=>h.runtime.status('local'),/未初始化/);
});

test('reusing the phone subscription configures SSH through the same runtime without exposing or modifying its source',async()=>{
 const source=enabled({subscriptionUrl:'https://sub.example/private-token',selectedNode:'node-a',revision:7});
 const h=harness({local:source});const snapshots=[];h.runtime.subscribeSnapshots(s=>snapshots.push(s));
 const result=await h.runtime.configurePatch('ssh-1',{reuseLocalSubscription:true,enabled:true},0);
 assert.equal(result.config.enabled,true);assert.equal(result.config.hasSubscriptionUrl,true);
 assert.equal(h.disk.get('ssh-1').subscriptionUrl,source.subscriptionUrl);
 assert.equal(h.remoteCalls.find(c=>c.method==='plugins.configure').params.config.selectedNode,'node-a');
 assert.deepEqual(h.disk.get('local'),source);
 assert.equal(JSON.stringify([result,snapshots]).includes('private-token'),false);
 await assert.rejects(h.runtime.configurePatch('ssh-1',{reuseLocalSubscription:true},0),e=>e.code==='REVISION_CONFLICT');
});
test('subscription reuse rejects missing sources, mixed inputs and local self-copy without deadlock',async()=>{
 const h=harness();
 await assert.rejects(h.runtime.configurePatch('ssh-1',{reuseLocalSubscription:true,enabled:true}),e=>e.code==='LOCAL_SUBSCRIPTION_MISSING');
 await assert.rejects(h.runtime.configurePatch('local',{reuseLocalSubscription:true}),e=>e.code==='INVALID_ARGUMENT');
 const local=enabled({subscriptionUrl:'https://sub.example/secret'});
 assert.throws(()=>models.mergeNetworkProxyPatch(new NetworkProxyConfig(),{reuseLocalSubscription:true,subscriptionUrl:'https://other.example'},local),e=>e.code==='INVALID_ARGUMENT');
 assert.throws(()=>models.mergeNetworkProxyPatch(new NetworkProxyConfig(),{reuseLocalSubscription:'yes'},local),e=>e.code==='INVALID_ARGUMENT');
 assert.equal(h.remoteCalls.length,0);assert.equal(h.disk.size,0);
});
