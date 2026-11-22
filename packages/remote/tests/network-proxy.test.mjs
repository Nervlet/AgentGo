import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import net from 'node:net';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';
import { EventEmitter } from 'node:events';
import { NetworkProxyService } from '../../../plugins/packages/network-proxy/src/service.mjs';
import { subscriptionNodes, coreConfig, normalizeConfig } from '../../../plugins/packages/network-proxy/src/config.mjs';
import { sshArguments } from '../../../plugins/packages/network-proxy/src/ssh-wrapper.mjs';
import { installProxyTransport, proxyProviderEnvironment } from '../../../plugins/packages/network-proxy/src/transport.mjs';
import { BuiltinPluginService, builtinExtensionFactories } from '../src/plugins.mjs';
import { workerEnvironment } from '../src/environment.mjs';
import { RunService } from '../src/run-service.mjs';
import { EventStore } from '../src/event-store.mjs';
import { createPiRun, loadPi } from '../src/pi-adapter.mjs';
import { startDaemon } from '../src/daemon.mjs';
import { JsonLineDecoder } from '../src/jsonl.mjs';

const content = 'proxies:\n  - {name: First, type: http, server: 127.0.0.1, port: 8080, password: node-password}\n  - {name: Second, type: socks5, server: proxy.invalid, port: 1080}\n';
async function rpc(socketPath) {
  const socket=net.createConnection(socketPath);await new Promise((resolve,reject)=>{socket.once('connect',resolve);socket.once('error',reject);});
  const pending=new Map();let sequence=0;
  const decoder=new JsonLineDecoder(frame=>{const item=pending.get(frame.id);if(item){pending.delete(frame.id);frame.error?item.reject(Object.assign(Error(frame.error.message),frame.error)):item.resolve(frame.result);}},error=>{throw error;});
  socket.on('data',data=>decoder.push(data));socket.on('error',()=>{});
  return {socket,call(method,params={}){return new Promise((resolve,reject)=>{const id=String(++sequence);pending.set(id,{resolve,reject});socket.write(JSON.stringify({v:3,id,method,params})+'\n');});}};
}
async function fixture(t) {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'agentgo-proxy-'));
  t.after(()=>fs.rm(directory,{recursive:true,force:true}));
  const executable = path.join(directory, 'fake-mihomo');
  await fs.writeFile(executable, `#!${process.execPath}
const fs=require('node:fs'), http=require('node:http'), net=require('node:net');
const args=process.argv.slice(2),config=JSON.parse(fs.readFileSync(args[args.indexOf('-f')+1]));
if(config.proxies.some(node=>node.server==='invalid-core-config'))process.exit(1);
let selected=config['proxy-groups'][0].proxies[0];
const controller=http.createServer((req,res)=>{
 if(req.headers.authorization!=='Bearer '+config.secret){res.writeHead(401).end();return;}
 if(req.url==='/version'){res.end(JSON.stringify({version:'test'}));return;}
 if(req.url==='/proxies/AgentGo'&&req.method==='PUT'){let data='';req.on('data',d=>data+=d);req.on('end',()=>{selected=JSON.parse(data).name;res.writeHead(204).end();});return;}
 if(req.url==='/proxies/AgentGo'){res.end(JSON.stringify({now:selected,all:config.proxies.map(n=>n.name)}));return;}
 if(req.url.includes('/delay?')){res.end(JSON.stringify({delay:42}));return;}
 res.writeHead(404).end();
});
controller.listen(Number(config['external-controller'].split(':').at(-1)),'127.0.0.1');
const proxy=http.createServer((_req,res)=>res.writeHead(405).end());
proxy.on('connect',(req,socket,head)=>{
 const expected='Basic '+Buffer.from(config.authentication[0]).toString('base64');
 if(req.headers['proxy-authorization']!==expected){socket.end('HTTP/1.1 407 Proxy Authentication Required\\r\\n\\r\\n');return;}
 const port=Number(req.url.split(':').at(-1));
 const upstream=net.connect(port,'127.0.0.1',()=>{socket.write('HTTP/1.1 200 Connection Established\\r\\n\\r\\n');if(head.length)upstream.write(head);socket.pipe(upstream);upstream.pipe(socket);});
 upstream.on('error',()=>socket.destroy());socket.on('error',()=>upstream.destroy());socket.on('close',()=>upstream.destroy());
});
proxy.listen(config['mixed-port'],'127.0.0.1');
`, {mode:0o700});
  return { directory, executable };
}

test('subscription imports nodes only, never arbitrary routing, controllers or executable plugins',()=>{
  const nodes=subscriptionNodes(content+'tun: {enable: true}\nexternal-controller: 0.0.0.0:9090\nsecret: imported-secret\nrule-providers: {unsafe: {url: https://attacker.invalid}}\n');
  const config=coreConfig({mode:'rule'},nodes,{port:1234,controllerPort:5678,username:'local',password:'safe',secret:'own-secret'});
  assert.equal(config.tun.enable,false);assert.equal(config['allow-lan'],false);assert.equal(config['bind-address'],'127.0.0.1');
  assert.equal(config['external-controller'],'127.0.0.1:5678');assert.equal(config.secret,'own-secret');assert.deepEqual(config.authentication,['local:safe']);
  assert.ok(config.rules.includes('DOMAIN-SUFFIX,deepseek.com,DIRECT'));assert.equal(config.rules.at(-1),'MATCH,AgentGo');assert.equal(config['rule-providers'],undefined);
  assert.throws(()=>subscriptionNodes('proxies:\n - {name: foo, type: http, server: a, port: 8, plugin: arbitrary-binary}'),{code:'INVALID_SUBSCRIPTION'});
  assert.throws(()=>subscriptionNodes(content+content),{code:'INVALID_SUBSCRIPTION'});
  assert.throws(()=>subscriptionNodes('ss://not-a-yaml-subscription'),{code:'INVALID_SUBSCRIPTION'});
  assert.throws(()=>coreConfig({mode:'rule',selectedNode:'missing'},nodes,{port:1,controllerPort:2}),{code:'NODE_NOT_FOUND'});
});

test('nested subscription fields cannot load files, executable plugins or alternate routing; WireGuard keys must be inline',()=>{
  const node={name:'Nested',type:'http',server:'node.invalid',port:8080};
  for(const key of ['ca','ca-str','certificate','private-key','private-key-file','interface-name','routing-mark','dialer-proxy','plugin','plugin-opts','CA','Certificate','private_key','Private_Key_File','Ca_Str','dialer_proxy','ROUTING_MARK','interface_name','plugin_opts']) {
    for(const options of [{ 'ws-opts': { [key]: '/private/secret' } }, { peers: [{ nested: { [key]: '/private/secret' } }] }]) {
      assert.throws(()=>subscriptionNodes(JSON.stringify({proxies:[{...node,...options}]})),{code:'INVALID_SUBSCRIPTION'},key);
    }
  }
  const wireguard={...node,type:'wireguard','private-key':Buffer.alloc(32,5).toString('base64')};
  assert.equal(subscriptionNodes(JSON.stringify({proxies:[wireguard]}))[0]['private-key'],wireguard['private-key']);
  for(const privateKey of ['/home/user/.ssh/id_ed25519','file:/private/key','bad-base64','A'.repeat(42)+'B=']) {
    assert.throws(()=>subscriptionNodes(JSON.stringify({proxies:[{...wireguard,'private-key':privateKey}]})),{code:'INVALID_SUBSCRIPTION'});
  }
  assert.throws(()=>subscriptionNodes(JSON.stringify({proxies:[{...wireguard,peers:[{'private-key':wireguard['private-key']}]}]})),{code:'INVALID_SUBSCRIPTION'});
  assert.throws(()=>subscriptionNodes('proxies:\n - &recursive {name: Cycle, type: http, server: node.invalid, port: 8080, ws-opts: *recursive}'),{code:'INVALID_SUBSCRIPTION'});
});

test('daemon accepts JSON-expanded subscription frames while enforcing the decoded 512 KiB limit',async t=>{
  const {directory}=await fixture(t);const daemon=await startDaemon({dataDir:path.join(directory,'large-frame')});t.after(()=>daemon.close());
  const client=await rpc(daemon.paths.socket);t.after(()=>client.socket.destroy());await client.call('hello',{protocolVersion:3,apiVersion:1});
  const payload=content+'#'+ '\\'.repeat(512*1024-Buffer.byteLength(content)-1);
  assert.equal(Buffer.byteLength(payload),512*1024);
  const params={pluginId:'network-proxy',proxyRevision:0,config:{enabled:false,subscriptionContent:payload,subscriptionUrl:'https://subscription.invalid/'+ 'a'.repeat(1024)}};
  assert.ok(Buffer.byteLength(JSON.stringify({v:3,id:'1',method:'plugins.configure',params}))>1024*1024);
  const result=await client.call('plugins.configure',params);assert.equal(result.configured,true);assert.equal(result.nodes.length,2);
  await assert.rejects(client.call('plugins.configure',{...params,proxyRevision:1,config:{...params.config,subscriptionContent:payload+'x'}}),{code:'SUBSCRIPTION_TOO_LARGE'});
});

test('optional proxy defaults off and does not inherit user shell proxy credentials',async t=>{
  const {directory}=await fixture(t);const registry=new BuiltinPluginService(directory);t.after(()=>registry.close());
  const listed=await registry.list();assert.equal(listed.plugins.find(p=>p.id==='network-proxy').enabled,false);
  await registry.prepare();assert.deepEqual(registry.environment(),{});assert.deepEqual(builtinExtensionFactories({}),[]);
  assert.equal(workerEnvironment({HOME:directory,HTTP_PROXY:'http://user-secret',NODE_USE_ENV_PROXY:'1'}).HTTP_PROXY,undefined);
  await assert.rejects(registry.handle('plugins.configure',{pluginId:'unknown',config:{enabled:true}}),{code:'PLUGIN_NOT_FOUND'});
});

test('managed proxy starts once, authenticates traffic, redacts public status and survives session reuse',async t=>{
  const {directory,executable}=await fixture(t);let starts=0;
  const service=new NetworkProxyService({directory,executable,spawnCore:(...args)=>{starts++;return spawn(...args);}});t.after(()=>service.close());
  const state=await service.configure({enabled:true,mode:'rule',subscriptionUrl:'https://subscription.invalid/token-private',subscriptionContent:content});
  assert.equal(state.status,'ready');assert.equal(state.selectedNode,'First');assert.equal(starts,1);
  const publicValue=JSON.stringify(state);assert.ok(!publicValue.includes('token-private'));assert.ok(!publicValue.includes('node-password'));assert.ok(!publicValue.includes('secret'));
  await Promise.all([service.prepare(),service.prepare(),service.prepare()]);assert.equal(starts,1);
  const env=service.environment();assert.equal(env.NODE_USE_ENV_PROXY,'1');assert.match(env.HTTPS_PROXY,/^http:\/\/agentgo:[a-f0-9]+@127\.0\.0\.1:/);
  assert.equal((await fs.stat(path.join(directory,'settings.json'))).mode&0o777,0o600);
  const server=http.createServer((_req,res)=>res.end('via authenticated proxy'));await new Promise(r=>server.listen(0,'127.0.0.1',r));t.after(()=>new Promise(r=>server.close(r)));
  const address=`http://proxy-test.invalid:${server.address().port}/models`;
  const response=await service.fetch(address,{redirect:'error'});assert.equal(await response.text(),'via authenticated proxy');
  const release=installProxyTransport(env);try{assert.equal(await (await fetch(address)).text(),'via authenticated proxy');}finally{release();}
  assert.equal((await service.select('Second')).selectedNode,'Second');assert.deepEqual(await service.test(),{node:'Second',delay:42,ok:true});assert.equal(starts,1);
  await service.close();assert.equal(service.child,null);
});

test('bad subscriptions, unavailable core and busy edits preserve known-good saved config and instance',async t=>{
  const {directory,executable}=await fixture(t);let busy=false;const service=new NetworkProxyService({directory,executable,isBusy:()=>busy});t.after(()=>service.close());
  await service.configure({enabled:true,subscriptionContent:content});const pid=service.child.pid;
  const persisted=await fs.readFile(path.join(directory,'settings.json'),'utf8');
  await assert.rejects(service.configure({enabled:true,subscriptionContent:'invalid'}),{code:'INVALID_SUBSCRIPTION'});
  await assert.rejects(service.configure({enabled:true,subscriptionContent:content.replace('127.0.0.1','invalid-core-config')}),{code:'MIHOMO_START_FAILED'});
  assert.equal(service.child.pid,pid);assert.equal(await fs.readFile(path.join(directory,'settings.json'),'utf8'),persisted);
  busy=true;await assert.rejects(service.configure({enabled:false}),{code:'PLUGIN_BUSY'});assert.equal(service.child.pid,pid);
  busy=false;await service.configure({enabled:false});assert.equal(service.child,null);assert.deepEqual(service.environment(),{});
});

test('updates are bounded, reject redirects, retain a good subscription on failure and expose no source token',async t=>{
  const {directory}=await fixture(t);let requested;
  const service=new NetworkProxyService({directory,fetchImpl:async(address,options)=>{requested={address,options};return new Response('x'.repeat(512*1024+1));}});t.after(()=>service.close());
  await service.configure({enabled:false,subscriptionUrl:'https://subscription.invalid/private-token',subscriptionContent:content});
  await assert.rejects(service.update(),{code:'SUBSCRIPTION_TOO_LARGE'});assert.equal(requested.options.redirect,'error');
  assert.equal((await service.status()).nodes.length,2);assert.ok(!JSON.stringify(await service.status()).includes('private-token'));
  await assert.rejects(service.configure({enabled:false,subscriptionUrl:'http://subscription.invalid'}),{code:'INVALID_ARGUMENT'});
});

test('Git SSH adaptation affects GitHub only and never disables host-key verification',()=>{
  const input=['-o','SendEnv=GIT_PROTOCOL','git@github.com',"git-upload-pack 'org/repo.git'"];
  const changed=sshArguments(input,'/node path/bin/node');assert.ok(changed.includes('git@ssh.github.com'));assert.ok(changed.includes('443'));assert.match(changed[1],/^ProxyCommand='/);
  assert.ok(!changed.join(' ').includes('StrictHostKeyChecking=no'));assert.deepEqual(sshArguments(['git@ordinary-host','git-upload-pack repo']),['git@ordinary-host','git-upload-pack repo']);
  assert.deepEqual(sshArguments(['-G','git@github.com']),['-G','git@github.com']);
  assert.deepEqual(proxyProviderEnvironment({HTTPS_PROXY:'secret'}),{});assert.equal(proxyProviderEnvironment({AGENTGO_NETWORK_PROXY:'configured',HTTPS_PROXY:'scoped'}).HTTPS_PROXY,'scoped');
});

test('proxy environment reaches the child before fork and is never persisted in the run journal',async t=>{
  const {directory}=await fixture(t);const store=new EventStore(directory);store.ensure({sessionId:'scoped',cwd:directory});let captured;
  class Child extends EventEmitter { send(){} kill(){this.emit('exit',0);} }
  const child=new Child();const runs=new RunService(store,{sdkReady:()=>true,pluginEnvironment:()=>({HTTPS_PROXY:'http://local-secret@127.0.0.1:7890',NODE_USE_ENV_PROXY:'1'}),workerFactory:env=>{captured=env;return child;}});
  runs.start({sessionId:'scoped',requestId:'one',prompt:'inspect',model:{provider:'deepseek',modelId:'deepseek-flash'},credential:{apiKey:'test-key'}});
  assert.equal(captured.NODE_USE_ENV_PROXY,'1');assert.ok(captured.HTTPS_PROXY.includes('local-secret'));
  assert.ok(!JSON.stringify(store.snapshot('scoped')).includes('local-secret'));child.emit('message',{type:'end'});child.emit('exit',0);
});

test('corrupt saved proxy settings fail closed until the user explicitly disables or repairs them',async t=>{
  const {directory}=await fixture(t);await fs.writeFile(path.join(directory,'settings.json'),'{broken');
  const service=new NetworkProxyService({directory});t.after(()=>service.close());
  assert.equal((await service.status()).status,'error');await assert.rejects(service.prepare(),{code:'PROXY_CONFIG_INVALID'});
  await service.configure({enabled:false});await service.prepare();assert.deepEqual(service.environment(),{});
});

test('saved configurations resume for node actions and refresh chooses a replacement for a removed node',async t=>{
  const {directory,executable}=await fixture(t);let service=new NetworkProxyService({directory,executable});t.after(()=>service.close());
  const configured=await service.configure({enabled:true,subscriptionContent:content});assert.equal(typeof configured.updatedAt,'number');assert.equal(configured.version,'test');
  await service.close();service=new NetworkProxyService({directory,executable});
  assert.equal((await service.status()).status,'stopped');assert.equal((await service.test()).ok,true);assert.equal((await service.status()).status,'ready');
  const updated=await service.configure({enabled:true,subscriptionContent:content.replaceAll('First','Replacement'),selectedNode:'First'});
  assert.equal(updated.selectedNode,'Replacement');await service.close();
  const settings=JSON.parse(await fs.readFile(path.join(directory,'settings.json'),'utf8'));settings.updatedAt='2026-09-16T00:00:00.000Z';await fs.writeFile(path.join(directory,'settings.json'),JSON.stringify(settings));
  service=new NetworkProxyService({directory,executable});assert.equal((await service.status()).updatedAt,Date.parse(settings.updatedAt));
  assert.equal((await service.select('Second')).selectedNode,'Second');
});

test('daemon RPC applies proxy before credential validation and workers; active runs block edits and duplicate acceptance survives core failure',{timeout:15000},async t=>{
  const {directory,executable}=await fixture(t);let child,capturedEnv,checked=false;
  class Child extends EventEmitter{send(){}kill(){this.emit('exit',0);}}
  const target=http.createServer((_req,res)=>res.end('credential-through-proxy'));await new Promise(r=>target.listen(0,'127.0.0.1',r));t.after(()=>new Promise(r=>target.close(r)));
  const daemon=await startDaemon({dataDir:path.join(directory,'daemon'),pluginOptions:{executable},check:async(_params,fetchImpl)=>{checked=await(await fetchImpl(`http://credential.invalid:${target.address().port}/models`)).text()==='credential-through-proxy';return {valid:checked};},runOptions:{sdkReady:()=>true,workerFactory:env=>{capturedEnv=env;child=new Child();return child;}}});t.after(()=>daemon.close());
  const client=await rpc(daemon.paths.socket);t.after(()=>client.socket.destroy());await client.call('hello',{protocolVersion:3,apiVersion:1});
  assert.equal((await client.call('plugins.status',{pluginId:'network-proxy'})).enabled,false);
  await client.call('plugins.configure',{pluginId:'network-proxy',proxyRevision:0,config:{enabled:true,subscriptionContent:content}});
  assert.equal((await client.call('credentials.check',{})).valid,true);assert.equal(checked,true);
  await client.call('session.resume',{sessionId:'proxy-session',cwd:directory});
  const params={sessionId:'proxy-session',requestId:'request-one',prompt:'inspect',model:{provider:'deepseek',modelId:'deepseek-flash'},credential:{apiKey:'test-never-networked'}};
  const accepted=await client.call('run.start',params);assert.equal(capturedEnv.NODE_USE_ENV_PROXY,'1');
  await assert.rejects(client.call('plugins.configure',{pluginId:'network-proxy',proxyRevision:1,config:{enabled:false}}),{code:'PLUGIN_BUSY'});
  const core=daemon.plugins.network.child;core.kill('SIGTERM');await new Promise(r=>core.once('exit',r));
  const duplicate=await client.call('run.start',params);assert.equal(duplicate.duplicate,true);assert.equal(duplicate.runId,accepted.runId);
  child.emit('message',{type:'end'});child.emit('exit',0);
  assert.equal((await client.call('plugins.configure',{pluginId:'network-proxy',proxyRevision:1,config:{enabled:false}})).status,'disabled');
});

test('installed Pi loads optional proxy tools alongside privacy and the direct coding tools',{timeout:15000},async t=>{
  const {directory,executable}=await fixture(t);const service=new NetworkProxyService({directory,executable});t.after(()=>service.close());
  await service.configure({enabled:true,subscriptionContent:content});
  const env=service.environment();const saved=Object.fromEntries(Object.keys(env).map(key=>[key,process.env[key]]));Object.assign(process.env,env);
  t.after(()=>{for(const [key,value] of Object.entries(saved)){if(value===undefined)delete process.env[key];else process.env[key]=value;}});
  const {sdk,ai}=await loadPi();let session,loader;
  const run=await createPiRun({sessionDir:directory,cwd:directory,prompt:'unused',model:{provider:'deepseek',modelId:'deepseek-flash',baseUrl:'http://127.0.0.1:1/v1'},credential:{apiKey:'never-sent'}},{
    load:async()=>({ai,sdk:{...sdk,createAgentSession:async options=>{const value=await sdk.createAgentSession(options);session=value.session;loader=options.resourceLoader;return value;}}})
  });t.after(()=>run.dispose());
  assert.deepEqual(loader.getExtensions().extensions.map(extension=>extension.path),['<inline:nervlet-credential-privacy>','<inline:agentgo-turn-changes>','<inline:agentgo-network-proxy>','<inline:agentgo-codemode>','<inline:agentgo-tool-search>','<inline:agentgo-mcp>']);
  assert.ok(session.getActiveToolNames().includes('network_proxy_status'));
  assert.ok(session.getActiveToolNames().includes('bash'));
});

test('real packaged Mihomo routes authenticated CONNECT and preserves streamed response chunks',{timeout:20000},async t=>{
  const executable=process.env.AGENTGO_TEST_MIHOMO || fileURLToPath(new URL(`../../../.native-deps/mihomo-remote/mihomo-${process.platform}-${process.arch}`,import.meta.url));
  try { await fs.access(executable); } catch { t.skip('packaged platform core not available in this checkout'); return; }
  const {directory}=await fixture(t);
  const server=http.createServer((_req,res)=>{res.setHeader('Content-Type','text/event-stream');res.write('data: first\n\n');setTimeout(()=>res.end('data: second\n\n'),80);});
  await new Promise(r=>server.listen(0,'127.0.0.1',r));t.after(()=>new Promise(r=>server.close(r)));
  let connections=0;const sockets=new Set();const upstream=http.createServer((_req,res)=>res.writeHead(405).end());
  upstream.on('connect',(req,socket,head)=>{
    connections++;sockets.add(socket);socket.once('close',()=>sockets.delete(socket));
    assert.equal(req.headers['proxy-authorization'],'Basic '+Buffer.from('test-node:node-secret').toString('base64'));
    const target=net.connect(server.address().port,'127.0.0.1',()=>{socket.write('HTTP/1.1 200 Connection Established\r\n\r\n');if(head.length)target.write(head);socket.pipe(target);target.pipe(socket);});
    target.on('error',()=>socket.destroy());socket.on('error',()=>target.destroy());socket.on('close',()=>target.destroy());
  });
  await new Promise(r=>upstream.listen(0,'127.0.0.1',r));t.after(()=>{for(const socket of sockets)socket.destroy();return new Promise(r=>upstream.close(r));});
  const service=new NetworkProxyService({directory,executable});t.after(()=>service.close());
  const subscriptionContent=JSON.stringify({proxies:[{name:'Test HTTP Node',type:'http',server:'127.0.0.1',port:upstream.address().port,username:'test-node',password:'node-secret'}]});
  const status=await service.configure({enabled:true,mode:'global',subscriptionContent});assert.equal(status.status,'ready');
  const response=await service.fetch(`http://proxy-integration.invalid:${server.address().port}/events`);
  const reader=response.body.getReader();const first=await reader.read();assert.equal(Buffer.from(first.value).toString(),'data: first\n\n');
  const second=await reader.read();assert.equal(Buffer.from(second.value).toString(),'data: second\n\n');assert.equal((await reader.read()).done,true);
  assert.equal(connections,1);assert.equal((await service.select('Test HTTP Node')).selectedNode,'Test HTTP Node');
  const unauthenticated=await fetch(`http://127.0.0.1:${service.connection.controllerPort}/version`);assert.equal(unauthenticated.status,401);
  await service.close();
});

test('native subscription helper imports URI and Base64, persists normalized nodes and rejects partial updates',async t=>{
 const subscriptionParser=process.env.AGENTGO_TEST_SUBSCRIPTION_PARSER || fileURLToPath(new URL(`../../../.native-deps/subscription-parser/agentgo-subscription-${process.platform}-${process.arch}`,import.meta.url));
 try {await fs.access(subscriptionParser);} catch {t.skip('build the native subscription helper to run this integration');return;}
 const {directory,executable}=await fixture(t);
 const service=new NetworkProxyService({directory,executable,subscriptionParser});t.after(()=>service.close());
 const raw='http://user:secret@node.example:8080#First%09\nsocks5://node.example:1080#Second';
 for(const input of [raw,Buffer.from(raw).toString('base64'),Buffer.from(raw).toString('base64url')]) {
  const result=await service.configure({enabled:true,subscriptionContent:input});
  assert.equal(result.nodes.length,2);assert.equal(result.selectedNode,'First\t');
 }
 assert.equal(normalizeConfig({enabled:true,selectedNode:'First\t'}).selectedNode,'First\t');
 const before=await fs.readFile(path.join(directory,'settings.json'),'utf8');
 assert.equal(JSON.parse(JSON.parse(before).subscriptionContent).proxies.length,2);
 const core=service.child;
 await assert.rejects(service.configure({enabled:true,subscriptionContent:raw+'\nssr://broken'}),{code:'INVALID_SUBSCRIPTION'});
 await assert.rejects(service.replaceSubscription(raw+'\nunknown://secret'),{code:'INVALID_SUBSCRIPTION'});
 assert.equal(service.child,core);assert.equal(await fs.readFile(path.join(directory,'settings.json'),'utf8'),before);
 await service.close();
 const restored=new NetworkProxyService({directory,executable,subscriptionParser});t.after(()=>restored.close());
 await restored.load();assert.equal(restored.snapshot().nodes.length,2);assert.equal(restored.snapshot().selectedNode,'First\t');
});

test('two remote clients read one proxy revision and stale saves, updates and node selections cannot overwrite it',async t=>{
 const {directory}=await fixture(t);
 const daemon=await startDaemon({dataDir:path.join(directory,'shared-state')});t.after(()=>daemon.close());
 const a=await rpc(daemon.paths.socket),b=await rpc(daemon.paths.socket);
 t.after(()=>{a.socket.destroy();b.socket.destroy();});
 for(const client of [a,b])await client.call('hello',{protocolVersion:3,apiVersion:1});
 const initial=await b.call('plugins.status',{pluginId:'network-proxy'});
 assert.equal(initial.enabled,false);assert.equal(initial.proxyRevision,0);
 const saved=await a.call('plugins.configure',{pluginId:'network-proxy',proxyRevision:0,
  config:{enabled:false,subscriptionContent:content}});
 assert.equal(saved.proxyRevision,1);assert.equal(saved.hasSubscriptionContent,true);
 const before=await b.call('plugins.status',{pluginId:'network-proxy'});assert.equal(before.proxyRevision,1);
 const newer=await a.call('plugins.configure',{pluginId:'network-proxy',proxyRevision:1,config:{mode:'global'}});
 assert.equal(newer.mode,'global');assert.equal(newer.enabled,false);assert.equal(newer.proxyRevision,2);
 for(const [method,extra] of [['plugins.configure',{config:{mode:'rule'}}],['plugins.update',{}],['plugins.select',{node:'First'}]])
  await assert.rejects(b.call(method,{pluginId:'network-proxy',proxyRevision:1,...extra}),{code:'REVISION_CONFLICT'});
 const actual=await b.call('plugins.status',{pluginId:'network-proxy'});
 assert.equal(actual.mode,'global');assert.equal(actual.proxyRevision,2);assert.equal(actual.configured,true);
 assert.ok(!JSON.stringify(actual).includes('node-password'));
 await assert.rejects(b.call('plugins.configure',{pluginId:'network-proxy',config:{enabled:false}}),{code:'REVISION_CONFLICT'});
});
