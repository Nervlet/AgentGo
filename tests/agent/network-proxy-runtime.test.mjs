import {test} from 'node:test';
import assert from 'node:assert/strict';
import {models,harness,enabled} from '../helpers/network-proxy-harness.mjs';
const {NetworkProxyConfig,NetworkProxyStatus}=models;
test('proxy is opt-in and simultaneous model requests only start the cached core once',async()=>{
 const disabled=harness();const lease=await disabled.runtime.acquireLocal();assert.equal(lease.proxy,'no-proxy');assert.equal(disabled.calls.length,0);lease.release();disabled.runtime.dispose();
 const h=harness({local:enabled()});const leases=await Promise.all([h.runtime.acquireLocal(),h.runtime.acquireLocal()]);assert.equal(h.calls.length,1);assert.equal(leases[0].proxy.url,'http://127.0.0.1:12345');
 await assert.rejects(h.runtime.save('local',new NetworkProxyConfig()),e=>e.code==='LOCAL_PROXY_BUSY');assert.equal(h.running,true);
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
 assert.equal(h.downloads,1);assert.equal(h.calls.filter(c=>c[0]==='apply').length,0);assert.equal(h.remoteCalls.find(c=>c.method==='plugins.configure').params.config.subscriptionContent,'downloaded-yaml');
 assert.equal((await h.runtime.load('local')).enabled,false);assert.equal((await h.runtime.load('ssh-1')).enabled,true);
 await h.runtime.save('ssh-1',enabled({subscriptionUrl:'https://sub.example/token',subscriptionContent:'',mode:'global'}));assert.equal(h.downloads,1);
 await h.runtime.update('ssh-1');assert.equal(h.downloads,1);assert.equal(h.remoteCalls.at(-1).method,'plugins.update');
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

test('failed redirected subscription preserves local and SSH settings and never forwards error content',async()=>{
 for (const target of ['local','ssh-1']) {
  const original=enabled({subscriptionUrl:'https://sub.example/old',subscriptionContent:'original-yaml',revision:7});
  const h=harness({local:original,'ssh-1':original});
  const lease=await h.runtime.acquireLocal();lease.release();
  h.downloadError=Error('订阅服务返回 HTTP 403');
  await assert.rejects(h.runtime.configurePatch(target,{enabled:true,subscriptionUrl:'https://sub.example/new'},7),/HTTP 403/);
  assert.deepEqual(h.disk.get(target),original);assert.equal(h.running,true);
  assert.equal(h.calls.filter(c=>c[0]==='apply').length,1);
  assert.equal(h.remoteCalls.filter(c=>c.method==='plugins.configure').length,0);
  h.downloadError=undefined;
  const result=await h.runtime.configurePatch(target,{enabled:true,subscriptionUrl:'https://sub.example/new'},7);
  assert.equal(result.revision,8);assert.equal(h.disk.get(target).subscriptionContent,'downloaded-yaml');
  h.runtime.dispose();
 }
});

test('normalization precedes phone apply and SSH forwarding; failures preserve saved and running settings',async()=>{
 for (const target of ['local','ssh-1']) {
  const original=enabled({subscriptionContent:'original-yaml',revision:7});
  const h=harness({local:original,'ssh-1':original});
  const lease=await h.runtime.acquireLocal();lease.release();
  h.normalizeError=Error('invalid node list');
  await assert.rejects(h.runtime.configurePatch(target,{subscriptionContent:'raw-node-list'},7),/invalid node list/);
  assert.deepEqual(h.disk.get(target),original);assert.equal(h.running,true);
  assert.equal(h.remoteCalls.filter(c=>c.method==='plugins.configure').length,0);
  assert.equal(h.calls.filter(c=>c[0]==='apply').length,1);
  h.normalizeError=undefined;h.normalizedContent='normalized-nodes';
  await h.runtime.configurePatch(target,{subscriptionContent:'raw-node-list'},7);
  assert.equal(h.disk.get(target).subscriptionContent,'normalized-nodes');
  if(target==='local')assert.equal(h.calls.filter(c=>c[0]==='apply').at(-1)[1].subscriptionContent,'normalized-nodes');
  else assert.equal(h.remoteCalls.find(c=>c.method==='plugins.configure').params.config.subscriptionContent,'normalized-nodes');
  h.runtime.dispose();
 }
});

test('subscription node identities preserve horizontal tabs while rejecting line breaks',()=>{
 const config=enabled({selectedNode:'name\t'});
 assert.equal(models.validateNetworkProxyConfig(config).selectedNode,'name\t');
 assert.throws(()=>models.validateNetworkProxyConfig({...config,selectedNode:'name\n'}));
});


test('direct subscription download bypasses the old phone proxy for local and SSH imports', async()=>{
 for(const target of ['local','ssh-1']){
  const old=enabled({subscriptionUrl:'https://old.example/sub',subscriptionContent:'old-yaml'});
  const h=harness({local:old});
  if(target==='ssh-1')h.startError=true;
  await h.runtime.configurePatch(target,{enabled:true,subscriptionUrl:'https://new.example/sub'},undefined,'direct');
  assert.equal(h.downloadRequests.length,1);assert.equal(h.downloadRequests[0].proxy,'no-proxy');
  assert.ok(!h.calls.some(([name,config])=>name==='apply'&&config.subscriptionContent==='old-yaml'));
  assert.equal(h.disk.get(target).subscriptionContent,'downloaded-yaml');
  if(target==='ssh-1')assert.deepEqual(h.disk.get('local'),old);
  h.runtime.dispose();
 }
 const current=harness({local:enabled()});current.startError=true;
 await assert.rejects(current.runtime.configurePatch('ssh-1',{enabled:true,subscriptionUrl:'https://new.example/sub'},undefined,'current'),/start failed/);
 assert.equal(current.downloads,0);current.runtime.dispose();
});

test('direct refresh preserves the running configuration on download failure and never silently falls back',async()=>{
 const h=harness({local:enabled({subscriptionUrl:'https://saved.example/sub'})});
 const lease=await h.runtime.acquireLocal();lease.release();const saved=structuredClone(h.disk.get('local'));
 h.downloadError=Error('offline');await assert.rejects(h.runtime.updateView('local',undefined,'direct'),/offline/);
 assert.equal(h.downloadRequests.length,1);assert.equal(h.downloadRequests[0].proxy,'no-proxy');assert.deepEqual(h.disk.get('local'),saved);assert.equal(h.running,true);
 h.downloadError=undefined;await h.runtime.updateView('local',undefined,'current');
 assert.equal(h.downloadRequests[1].proxy.url,'http://127.0.0.1:12345');
 await assert.rejects(h.runtime.updateView('local',undefined,'invalid'),e=>e.code==='INVALID_ARGUMENT');
 h.runtime.dispose();
});

test('a stale disabled App cache reads the enabled remote owner and sends only explicit changes',async()=>{
 const h=harness();h.remoteConfig=enabled({mode:'global',revision:8,subscriptionContent:'remote-only-secret'});
 const read=await h.runtime.view('ssh-1');assert.equal(read.config.enabled,true);assert.equal(read.config.mode,'global');
 assert.equal(read.revision,8);assert.equal(h.remoteCalls.filter(c=>c.method!=='plugins.status').length,0);
 const result=await h.runtime.configurePatch('ssh-1',{mode:'rule'},8);
 assert.equal(result.config.enabled,true);assert.equal(result.revision,9);
 const request=h.remoteCalls.find(c=>c.method==='plugins.configure').params;
 assert.deepEqual(JSON.parse(JSON.stringify(request.config)),{mode:'rule'});assert.equal(request.proxyRevision,8);
 assert.ok(!JSON.stringify(result).includes('remote-only-secret'));
});
test('remote acknowledgement survives a device cache write failure, without a rollback or blind resend',async()=>{
 const h=harness();await h.runtime.view('ssh-1');h.writeError=true;
 await assert.rejects(h.runtime.configurePatch('ssh-1',{mode:'global'},0),/远端代理已更新/);
 assert.equal(h.remoteConfig.mode,'global');assert.equal(h.remoteConfig.revision,1);
 assert.equal(h.remoteCalls.filter(c=>c.method==='plugins.configure').length,1);
 const actual=await h.runtime.view('ssh-1',true);assert.equal(actual.config.mode,'global');assert.equal(actual.revision,1);
});
test('a peer revision conflict refreshes public state but never reapplies the stale patch',async()=>{
 const h=harness();await h.runtime.view('ssh-1');
 h.remoteConfig=enabled({revision:3,mode:'global',subscriptionContent:'new-owner-config'});
 await assert.rejects(h.runtime.configurePatch('ssh-1',{mode:'rule'},0),e=>e.code==='REVISION_CONFLICT');
 assert.equal(h.remoteCalls.filter(c=>c.method==='plugins.configure').length,1);
 assert.equal(h.remoteConfig.mode,'global');assert.equal(h.remoteConfig.revision,3);
});
