import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cloudflareModels as m, cloudflareHarness } from '../helpers/cloudflare-harness.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
const token = { hostname: 'ssh.example.com', clientId: 'fixture.access', clientSecret: 'synthetic-private-secret' };
const configured = (extra = {}) => ({ ...new m.CloudflareConfig(), ...token, enabled: true, ...extra });
const setup = (saved = {}) => { const h = cloudflareHarness(saved); h.service.setTargets(['host-a', 'host-b']); return h; };

test('Cloudflare accepts only bounded DNS origins and header-safe complete service tokens', () => {
  assert.equal(m.cloudflareHostname(' SSH.EXAMPLE.COM '), token.hostname);
  for (const value of ['https://ssh.example.com', 'ssh.example.com:443', 'ssh.example.com/path', 'u@ssh.example.com', '127.0.0.1', 'a..example.com', '-a.example.com', 'a\n.example.com', 'a'.repeat(64)+'.com'])
    assert.throws(() => m.cloudflareHostname(value));
  for (const patch of [{clientId:'a\r\nx:b'}, {clientSecret:'x y'}, {clientSecret:''}, {revision:-1}, {enabled:'true'}])
    assert.throws(() => m.validateCloudflare(configured(patch)));
  assert.throws(() => m.patchCloudflare(configured(), {hostname:'other.example.com'}), /更换域名/);
  assert.equal(m.patchCloudflare(configured(), {hostname:'other.example.com', ...{clientId:'new',clientSecret:'newsecret'}}).hostname,'other.example.com');
});

test('Cloudflare edits preserve tokens, redact public reads/events, isolate targets and guard revisions', async () => {
  const h=setup({'host-a':configured()}); const events=[]; h.service.subscribe((id,value)=>events.push([id,value]));
  assert.equal((await h.service.get('host-a')).hasServiceToken,true);
  const [a,b]=await Promise.allSettled([h.service.configure('host-a',{enabled:false},0),h.service.configure('host-a',{enabled:false},0)]);
  assert.equal(a.status,'fulfilled');assert.equal(b.status,'rejected');
  assert.equal(h.disk.get('host-a').clientSecret,token.clientSecret);
  assert.equal((await h.service.get('host-b')).revision,0);
  assert.ok(!JSON.stringify([a,events,await h.service.get('host-a')]).includes(token.clientSecret));
  assert.ok(!JSON.stringify(events).includes(token.clientId));
  await h.service.configure('host-a',{clearToken:true,enabled:false},1);
  assert.equal(h.disk.get('host-a').clientSecret,'');
  await assert.rejects(h.service.configure('host-a',{enabled:true},2),/启用前/);
});

test('invalid or corrupt configuration never falls back to defaults and failed saves preserve disk', async () => {
  const h=setup({'host-a':configured()});h.state.corrupt=true;
  await assert.rejects(h.service.connection('host-a'));await assert.rejects(h.service.configure('host-a',{enabled:false},0));
  assert.equal(h.state.saves,0);h.state.corrupt=false;h.state.writeError=true;
  await assert.rejects(h.service.configure('host-a',{enabled:false},0));assert.equal(h.disk.get('host-a').enabled,true);
  await assert.rejects(h.service.get('deleted'));await assert.rejects(h.service.get('local'));
  // New, unsaved SSH test drafts remain direct when they have no saved plugin configuration.
  assert.equal((await h.service.connection('new-host')).enabled,false);
});

const { RoutedSshTransport } = loadEts('entry/src/main/ets/core/ssh/RoutedSshTransport.ets');
function routed(resolve) {
  const calls=[];let next=10;
  const native={};
  for(const name of ['create','createExec','createUpload','createTunnel','createForward','createDownload','createTextFile']) native[name]=(...args)=>{calls.push([name,...args]);return ++next;};
  for(const name of ['trust','authenticate','write','resize','writeBytes','finishInput','close']) native[name]=(...args)=>{calls.push([name,...args]);return true;};
  native.poll=id=>({phase:'verify',fingerprint:'SHA256:real-host',message:'',keyType:'Ed25519',output:''});
  native.pollData=id=>({...native.poll(id),stdoutBase64:'',stderrBase64:'',exitCode:-1,bytesTransferred:0});
  return {transport:new RoutedSshTransport(native,resolve),native,calls};
}
const settle=()=>new Promise(setImmediate);
test('terminal, exec, and resumable SFTP all use the selected tunnel, keeping original SSH identity',async()=>{
  const resolved=[];const h=routed(async id=>{resolved.push(id);return {...token,caDirectory:'/system/ca'};});
  const a=h.transport.create('private-host',2222,'/work','host-a');h.transport.resize(a,123,45);
  const b=h.transport.createExec('private-host',2222,'command','host-a');
  const c=h.transport.createUpload('private-host',2222,'/file',384,120,'host-a');await settle();
  const calls=h.calls.filter(c=>c[0]==='createTunnel');assert.equal(calls.length,3);
  assert.deepEqual(calls.map(c=>c.slice(1,3)),[['private-host',2222],['private-host',2222],['private-host',2222]]);
  assert.deepEqual(calls.map(c=>c[4]),[0,1,2]);assert.equal(calls[2][6],120);
  assert.ok(h.calls.some(c=>c[0]==='resize'&&c[2]===123&&c[3]===45));
  assert.equal(h.transport.poll(a).fingerprint,'SHA256:real-host');h.transport.authenticate(a,'me','password','ssh-secret','');
  h.transport.writeBytes(c,new Uint8Array([0,1,255]).buffer);h.transport.finishInput(b);
  h.transport.close(a);assert.equal(h.transport.poll(a).phase,'closed');
});
test('SFTP download uses the selected tunnel, never an exec command or a silent direct fallback',async()=>{
 const h=routed(async()=>({...token,caDirectory:'/system/ca'}));h.transport.createDownload('private-host',2222,'/file\n\u0001.bin','host-a');await settle();
 assert.deepEqual(h.calls[0],['createTunnel','private-host',2222,'/file\n\u0001.bin',4,384,0,token.hostname,token.clientId,token.clientSecret,'/system/ca']);
 const direct=routed(async()=>undefined);direct.transport.createDownload('host',22,'/file','host-a');await settle();assert.deepEqual(direct.calls[0],['createDownload','host',22,'/file']);
 const failed=routed(async()=>{throw Error('unreadable');});const id=failed.transport.createDownload('host',22,'/file','host-a');await settle();assert.equal(failed.calls.length,0);assert.equal(failed.transport.pollData(id).phase,'error');
});
test('SFTP text editing follows the selected tunnel without shell commands or a direct fallback',async()=>{
 const h=routed(async()=>({...token,caDirectory:'/system/ca'}));h.transport.createTextFile('private-host',2222,'~/repo','host-a');await settle();
 assert.deepEqual(h.calls[0],['createTunnel','private-host',2222,'~/repo',5,384,0,token.hostname,token.clientId,token.clientSecret,'/system/ca']);
 const direct=routed(async()=>undefined);direct.transport.createTextFile('host',22,'/repo','host-a');await settle();assert.deepEqual(direct.calls[0],['createTextFile','host',22,'/repo']);
 const fail=routed(async()=>{throw Error('corrupt route');});const id=fail.transport.createTextFile('host',22,'/repo','host-a');await settle();assert.equal(fail.calls.length,0);assert.equal(fail.transport.pollData(id).phase,'error');
});
test('both forwarding directions follow the host route, snapshot the rule, and keep existing connections unchanged',async()=>{
  let enabled=true;const resolved=[];const h=routed(async id=>{resolved.push(id);return enabled?{...token,caDirectory:'/system/ca'}:undefined;});
  const rule={direction:'local',bindAddress:'127.0.0.1',listenPort:8080,targetHost:'localhost',targetPort:80};
  const first=h.transport.createForward('private-host',2222,rule,'host-a');
  rule.targetPort=443;rule.direction='remote';h.transport.createForward('private-host',2222,rule,'host-a');await settle();
  const calls=h.calls.filter(c=>c[0]==='createForward');assert.equal(calls.length,2);
  assert.deepEqual(calls[0].slice(1,8),['private-host',2222,'local','127.0.0.1',8080,'localhost',80]);
  assert.deepEqual(calls[1].slice(1,8),['private-host',2222,'remote','127.0.0.1',8080,'localhost',443]);
  assert.deepEqual(calls[0].slice(8),[token.hostname,token.clientId,token.clientSecret,'/system/ca']);
  assert.deepEqual(resolved,['host-a','host-a']);assert.equal(h.transport.pollData(first).fingerprint,'SHA256:real-host');
  enabled=false;h.transport.createForward('private-host',2222,rule,'host-a');await settle();
  assert.equal(h.calls.at(-1).length,8);assert.equal(h.calls.filter(c=>c[0]==='close').length,0);
  h.transport.close(first);assert.equal(h.calls.at(-1)[0],'close');
});
test('forwarding cancellation and route errors cannot fall back to a direct native connection',async()=>{
  const rule={direction:'local',bindAddress:'127.0.0.1',listenPort:8080,targetHost:'localhost',targetPort:80};
  let done;const route={...token,caDirectory:''},h=routed(()=>new Promise(r=>done=r));
  const id=h.transport.createForward('host',22,rule,'host-a');h.transport.close(id);done(route);await settle();
  assert.equal(h.calls.length,0);assert.equal(route.clientSecret,'');
  const fail=routed(async()=>{throw Error(token.clientSecret);});const n=fail.transport.createForward('host',22,rule,'host-a');await settle();
  assert.equal(fail.calls.length,0);assert.equal(fail.transport.pollData(n).phase,'error');
  assert.ok(!JSON.stringify(fail.transport.pollData(n)).includes(token.clientSecret));
});
test('pending cancellation cannot create a late connection, and resolution failure never goes direct',async()=>{
  let done;const config={...token,caDirectory:''};const h=routed(()=>new Promise(r=>done=r));
  const id=h.transport.create('host',22,'/','host-a');h.transport.close(id);done(config);await settle();
  assert.equal(h.calls.length,0);assert.equal(config.clientSecret,'');
  const fail=routed(async()=>{throw new Error(token.clientSecret);});const n=fail.transport.createExec('host',22,'pwd','host-a');await settle();
  assert.equal(fail.calls.length,0);assert.equal(fail.transport.pollData(n).phase,'error');
  assert.ok(!JSON.stringify(fail.transport.pollData(n)).includes(token.clientSecret));
});
test('disabling routes affects new connections only, and transport admission is bounded',async()=>{
  let enabled=true;const h=routed(async()=>enabled?{...token,caDirectory:''}:undefined);
  const first=h.transport.create('host',22,'/','host-a');await settle();enabled=false;
  h.transport.create('host',22,'/','host-a');await settle();
  assert.deepEqual(h.calls.filter(c=>c[0].startsWith('create')).map(c=>c[0]),['createTunnel','create']);
  assert.equal(h.calls.filter(c=>c[0]==='close').length,0);assert.equal(h.transport.poll(first).phase,'verify');
  for(let i=0;i<14;i++)assert.ok(h.transport.create('host',22,'/','host-a'));
  assert.equal(h.transport.create('host',22,'/','host-a'),0);
});
