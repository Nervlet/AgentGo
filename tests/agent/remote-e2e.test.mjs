import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import {spawn} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {runtimePaths} from '../../packages/remote/src/paths.mjs';
import {VERSION} from '../../packages/remote/src/daemon.mjs';
import {loadEts} from '../helpers/ets-loader.mjs';
const cli=process.env.NERVLET_E2E_CLI || fileURLToPath(new URL('../../packages/remote/src/cli.mjs',import.meta.url));
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
const fakeKey='nervlet-e2e-synthetic-key-only';
function bridge(dataDir,entrypoint=cli){
 const child=spawn(process.execPath,[entrypoint,'bridge','--data-dir',dataDir],{stdio:['pipe','pipe','pipe']});
 let buffer='',stderr='',next=0;const pending=new Map(),events=[];
 const closed=()=>{for(const item of pending.values()){clearTimeout(item.timer);item.reject(Error('bridge closed: '+stderr));}pending.clear();};
 child.on('error',closed);child.on('exit',closed);child.stderr.on('data',data=>{stderr+=data;});
 child.stdout.on('data',data=>{buffer+=data.toString('utf8');let end;while((end=buffer.indexOf('\n'))>=0){
  const line=buffer.slice(0,end);buffer=buffer.slice(end+1);if(!line.trim())continue;const frame=JSON.parse(line);
  if(frame.event){events.push(frame.event);continue;}const item=pending.get(frame.id);if(!item)continue;
  clearTimeout(item.timer);pending.delete(frame.id);frame.error?item.reject(Object.assign(Error(frame.error.message),frame.error)):item.resolve(frame.result);
 }});
 return {child,events,call(method,params={}){return new Promise((resolve,reject)=>{
  const id=String(++next);const timer=setTimeout(()=>{pending.delete(id);reject(Error('RPC timeout: '+method+' '+stderr));},15000);
  pending.set(id,{resolve,reject,timer});child.stdin.write(JSON.stringify({v:3,id,method,params})+'\n');
 });},close(){child.kill('SIGTERM');}};
}
async function until(read,predicate,description){
 const deadline=Date.now()+20000;let value;
 while(Date.now()<deadline){value=await read();if(predicate(value))return value;
  if(value.status==='failed'||value.status==='interrupted')throw Error(description+': '+JSON.stringify(value.lastError));
  await delay(60);
 }throw Error('Timed out: '+description+' '+JSON.stringify(value));
}
function sse(response,delta,finishReason=null){response.write('data: '+JSON.stringify({id:'controlled-completion',object:'chat.completion.chunk',created:1,model:'deepseek-flash',choices:[{index:0,delta,finish_reason:finishReason}]})+'\n\n');}
test('actual Pi keeps executing through bridge detach, resume and history fork',{timeout:60000},async t=>{
 const root=await fs.mkdtemp(path.join(os.tmpdir(),'nervlet-e2e-'));const dataDir=path.join(root,'data'),project=path.join(root,'project');await fs.mkdir(project);
 let requests=0,daemonPid,releaseWrite,releaseRest,releaseFollow;const clients=[];
 const writeGate=new Promise(resolve=>{releaseWrite=resolve;});
 const restGate=new Promise(resolve=>{releaseRest=resolve;});
 const followGate=new Promise(resolve=>{releaseFollow=resolve;});
 const calls=[
  {name:'write',args:{path:'direct.txt',content:'direct execution\n'}},
  {name:'edit',args:{path:'direct.txt',edits:[{oldText:'direct execution',newText:'direct edit'}]}},
  {name:'bash',args:{command:'cat direct.txt'}},
  {name:'read',args:{path:'direct.txt'}}
 ];
 const server=http.createServer(async(request,response)=>{
  if(new URL(request.url,'http://localhost').pathname==='/v1/models'){response.setHeader('content-type','application/json');response.end(JSON.stringify({data:[{id:'deepseek-flash'}]}));return;}
  if(request.url!=='/v1/chat/completions'){response.writeHead(404);response.end();return;}
  const chunks=[];for await(const chunk of request)chunks.push(chunk);
  const body=JSON.parse(Buffer.concat(chunks));assert.equal(request.headers.authorization,'Bearer '+fakeKey);assert.equal(body.model,'deepseek-flash');
  requests++;if(requests===1)await writeGate;else if(requests===2)await restGate;else if(requests===6)await followGate;
  response.writeHead(200,{'content-type':'text/event-stream','cache-control':'no-cache'});
  sse(response,{role:'assistant'});
  const call=calls[requests-1];
  if(call){sse(response,{reasoning_content:'Checking '+call.name});sse(response,{content:'Using '+call.name});sse(response,{tool_calls:[{index:0,id:'controlled-'+call.name,type:'function',function:{name:call.name,arguments:JSON.stringify(call.args)}}]});sse(response,{},'tool_calls');}
  else {sse(response,{content:'Created and inspected direct.txt. '+fakeKey});sse(response,{},'stop');}
  response.end('data: [DONE]\n\n');
 });
 await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(0,'127.0.0.1',resolve);});
 t.after(async()=>{
  releaseWrite();releaseRest();releaseFollow();
  try{const cleanup=bridge(dataDir);clients.push(cleanup);const maintenanceHello=await cleanup.call('hello',{protocolVersion:3,apiVersion:1});
   const state=await cleanup.call('session.read',{sessionId:'e2e-task'});
   if(state.activeRunId){await cleanup.call('run.stop',{sessionId:'e2e-task',runId:state.activeRunId});await until(()=>cleanup.call('session.read',{sessionId:'e2e-task'}),s=>!s.activeRunId,'cleanup');}
   await cleanup.call('server.shutdownIfIdle',{maintenance:true,expectedPid:maintenanceHello.pid});
  }catch{if(daemonPid)try{process.kill(daemonPid,'SIGTERM');}catch{}}
  for(const client of clients)client.close();server.closeAllConnections();await new Promise(resolve=>server.close(resolve));
  await delay(150);await fs.rm(root,{recursive:true,force:true});
 });
 const first=bridge(dataDir);clients.push(first);const hello=await first.call('hello',{protocolVersion:3,apiVersion:1});daemonPid=hello.pid;assert.equal(hello.sdkReady,true);
 assert.ok(hello.capabilities.includes('sessions.resume'));assert.equal(hello.capabilities.includes('approvals'),false);
 await first.call('session.resume',{sessionId:'e2e-task',cwd:project,projectId:'test-project',title:'Controlled E2E'});
 assert.deepEqual(first.events,[]);
 const model={provider:'deepseek',modelId:'deepseek-flash',baseUrl:'http://127.0.0.1:'+server.address().port+'/v1'};
 const checked=await first.call('credentials.check',{model,credential:{apiKey:fakeKey}});assert.equal(checked.modelAvailable,true);
 const accepted=await first.call('run.start',{sessionId:'e2e-task',requestId:'one-write',prompt:'Create direct.txt with direct execution, edit it to direct edit, then inspect it using bash and read.',model,credential:{apiKey:fakeKey}});
 assert.equal(accepted.accepted,true);
 const detached=new Promise(resolve=>first.child.once('exit',resolve));first.close();await detached;
 // Release a controlled model response only after the phone bridge has gone away.
 releaseWrite();
 await until(async()=>({exists:await fs.access(path.join(project,'direct.txt')).then(()=>true,()=>false),requests}),s=>s.exists&&s.requests===2,'direct write while phone is disconnected');
 assert.equal(await fs.readFile(path.join(project,'direct.txt'),'utf8'),'direct execution\n');
 const second=bridge(dataDir);clients.push(second);const after=await second.call('hello',{protocolVersion:3,apiVersion:1});assert.equal(after.pid,daemonPid);
 const resumed=await second.call('session.resume',{sessionId:'e2e-task',cwd:project});
 assert.equal(resumed.snapshot.status,'running');assert.equal(resumed.snapshot.activeRunId,accepted.runId);assert.deepEqual(second.events,[]);
 assert.equal(requests,2,'resume does not restart model generation or tool execution');
 const duplicate=await second.call('run.lookup',{sessionId:'e2e-task',requestId:'one-write'});assert.equal(duplicate.runId,accepted.runId);
 releaseRest();
 const finished=await until(()=>second.call('session.read',{sessionId:'e2e-task'}),s=>s.status==='idle'&&!s.activeRunId,'actual SDK completion');
 assert.equal(await fs.readFile(path.join(project,'direct.txt'),'utf8'),'direct edit\n');
 const piDir=path.join(dataDir,'sessions','e2e-task','pi');
 const piFile=(await fs.readdir(piDir)).find(name=>name.endsWith('.jsonl'));
 const entries=(await fs.readFile(path.join(piDir,piFile),'utf8')).trim().split('\n').map(JSON.parse);
 assert.deepEqual(entries.filter(entry=>entry.type==='message'&&entry.message.role==='toolResult').map(entry=>[entry.message.toolName,entry.message.isError]),calls.map(call=>[call.name,false]));
 assert.equal(await fs.access(path.join(dataDir,'sessions','e2e-task','events.jsonl')).then(()=>true,()=>false),false);
 const details=finished.messages.flatMap(message=>message.content??[]).filter(block=>block.type==='toolCall');
 assert.ok(details.length===calls.length&&details.every(block=>block.detailRef&&!block.output));
 for(const block of details)assert.equal(typeof (await second.call('session.detail',{sessionId:'e2e-task',detailRef:block.detailRef})).detail.text,'string');
 assert.equal(requests,5);assert.ok(finished.messages.some(m=>m.role==='assistant'&&m.text.includes('Created and inspected direct.txt')));
 assert.equal(JSON.stringify(finished).includes(fakeKey),false);
 assert.equal(finished.messages.length,6,'one user and five native assistants, with no orphan streaming fragments');
 assert.ok(finished.messages.every(message=>message.piEntryId));
 assert.match(finished.messages.at(-1).text,/Created and inspected/);
 const turnId=finished.messages[0].piEntryId;
 assert.equal(finished.messages.at(-1).turnChanges.turnId,turnId);
 const changes=(await second.call('session.changes',{sessionId:'e2e-task',turnId})).changes;
 assert.equal(changes.state,'completed');assert.deepEqual(changes.files.map(file=>file.path),['direct.txt']);
 const patch=(await second.call('session.changes',{sessionId:'e2e-task',turnId,path:'direct.txt'})).changes.patch;
 assert.match(patch,/\+direct edit/);assert.doesNotMatch(patch,/direct execution/);
 const follow=await second.call('run.start',{sessionId:'e2e-task',requestId:'follow-up',prompt:'Summarize the result without more tools.',model,credential:{apiKey:fakeKey}});
 const streaming=await until(()=>second.call('session.read',{sessionId:'e2e-task'}),
  state=>requests===6&&state.messages.some(message=>message.role==='user'&&message.runId===follow.runId&&message.piEntryId),'persisted follow-up');
 const anchor=streaming.messages.find(message=>message.role==='user'&&message.runId===follow.runId);
 const params={sourceSessionId:'e2e-task',targetSessionId:'e2e-fork',messageId:'pi-'+anchor.piEntryId};
 const fork=await second.call('session.fork',params);
 assert.equal(fork.draft,'Summarize the result without more tools.');
 assert.equal(fork.snapshot.activeRunId,null);assert.equal(fork.snapshot.messages.length,finished.messages.length);
 assert.equal((await second.call('session.fork',params)).duplicate,true);
 assert.equal((await second.call('session.read',{sessionId:'e2e-task'})).activeRunId,follow.runId);
 assert.equal((await second.call('session.changes',{sessionId:'e2e-fork',turnId,path:'direct.txt'})).changes.patch,patch);
 assert.equal(requests,6,'fork neither starts a model request nor reruns source tools');
 releaseFollow();
 const next=await until(()=>second.call('session.read',{sessionId:'e2e-task'}),s=>s.status==='idle'&&!s.activeRunId,'follow-up completion');
 assert.equal(next.messages.length,8);assert.equal(next.messages.at(-1).runId,follow.runId);
 assert.equal(next.messages.at(-2).role,'user');assert.ok(next.messages.every(message=>message.piEntryId));
 assert.equal(requests,6,'history reconciliation never reruns a tool or model request');
 assert.equal((await second.call('session.changes',{sessionId:'e2e-task'})).changes.fileCount,0);
 assert.equal((await second.call('session.changes',{sessionId:'e2e-task',turnId,path:'direct.txt'})).changes.patch,patch);
 async function inspect(directory){for(const entry of await fs.readdir(directory,{withFileTypes:true})){const file=path.join(directory,entry.name);if(entry.isDirectory())await inspect(file);else if(entry.isFile())assert.equal((await fs.readFile(file,'utf8')).includes(fakeKey),false,'secret persisted: '+entry.name);}}
 await inspect(dataDir);
});

test('different release bridges coexist until explicit idle maintenance, which preserves sessions',{timeout:20000},async t=>{
 const root=await fs.mkdtemp(path.join(os.tmpdir(),'nervlet-upgrade-e2e-'));
 const dataDir=path.join(root,'data'),oldSrc=path.join(root,'old-release','packages','remote','src');
 // A separate CLI/daemon fixture advertises the previous release version. It
 // exercises real sockets, locks and processes rather than mocking the upgrade RPC.
 await fs.cp(path.dirname(fileURLToPath(new URL('../../packages/remote/src/cli.mjs',import.meta.url))),oldSrc,{recursive:true});
 // The copied source uses the same installed runtime dependencies as a real release.
 await fs.symlink(fileURLToPath(new URL('../../packages/remote/node_modules',import.meta.url)),path.join(root,'old-release','packages','remote','node_modules'),'dir');
 await fs.copyFile(fileURLToPath(new URL('../../packages/remote/package.json',import.meta.url)),path.join(root,'old-release','packages','remote','package.json'));
  // Keep packages/remote and root plugins aligned with the distributed runtime layout.
  await fs.cp(fileURLToPath(new URL('../../plugins',import.meta.url)),path.join(root,'old-release','plugins'),{recursive:true,
    filter: value => !value.split(path.sep).some(part => ['.venv','__pycache__'].includes(part)) && !/\/packages\/(web-access|agent-browser)\/node_modules(?:\/|$)/.test(value)});
 const daemonFile=path.join(oldSrc,'daemon.mjs');const daemonSource=await fs.readFile(daemonFile,'utf8');
 assert.ok(daemonSource.includes("export const VERSION = '"+VERSION+"';"));
 await fs.writeFile(daemonFile,daemonSource.replace("export const VERSION = '"+VERSION+"';","export const VERSION = '0.1.1';"));
 await fs.writeFile(path.join(root,'old-release','.ready'),'b'.repeat(64));
 const paths=runtimePaths(dataDir),clients=[],pids=new Set();
 t.after(async()=>{
  try{const cleanup=bridge(dataDir);clients.push(cleanup);const hello=await cleanup.call('hello',{protocolVersion:3,apiVersion:1});pids.add(hello.pid);await cleanup.call('server.shutdownIfIdle',{maintenance:true,expectedPid:hello.pid});
   await until(async()=>({locked:await fs.access(paths.lock).then(()=>true,()=>false)}),state=>!state.locked,'upgrade cleanup');
  }catch{for(const pid of pids)try{process.kill(pid,'SIGTERM');}catch{}}
  for(const client of clients)client.close();await delay(100);await fs.rm(root,{recursive:true,force:true});
 });
 const old=bridge(dataDir,path.join(oldSrc,'cli.mjs'));clients.push(old);
 const before=await old.call('hello',{protocolVersion:3,apiVersion:1});pids.add(before.pid);assert.equal(before.version,'0.1.1');
 await old.call('session.resume',{sessionId:'preserved',cwd:root,title:'Retained through upgrade'});
 // Installing a new release alone does not replace the existing daemon.
 const attached=bridge(dataDir);clients.push(attached);
 const stale=await attached.call('hello',{protocolVersion:3,apiVersion:1});assert.equal(stale.pid,before.pid);assert.equal(stale.version,'0.1.1');assert.notEqual(stale.version,VERSION);
 assert.equal(stale.apiVersion,1);assert.ok(stale.capabilities.includes('maintenance.idle'));
 const {connectRemoteAgent}=loadEts('entry/src/main/ets/core/agent/RemoteAgentConnection.ets',{}, {setTimeout,clearTimeout});
 let deferred=0;
 await connectRemoteAgent({async cached(){return {version:VERSION,sha256:'a'.repeat(64),command:'verified-new-bridge'};},
  async prepare(){throw Error('Foreground must not prepare an update');}}, {}, {
   attach:()=>attached.call('hello',{protocolVersion:3,apiVersion:1}),request:(method,params)=>attached.call(method,params),
   release(){throw Error('Foreground must keep its data channel');},active:()=>true,missing:()=>false,
   progress(){throw Error('Foreground must not wait for maintenance');},deferUpdate(compatible){assert.equal(compatible,true);deferred++;}
  });
 assert.equal(deferred,1);
 assert.equal((await attached.call('session.resume',{sessionId:'preserved',cwd:root})).snapshot.title,'Retained through upgrade');
 await assert.rejects(attached.call('server.shutdownIfIdle'),{code:'MAINTENANCE_REQUIRED'});
 assert.equal((await old.call('session.read',{sessionId:'preserved'})).title,'Retained through upgrade');
 assert.equal((await old.call('hello',{protocolVersion:3,apiVersion:1})).pid,before.pid);
 assert.equal((await attached.call('server.shutdownIfIdle',{maintenance:true,expectedPid:stale.pid})).stopping,true);
 await until(async()=>({locked:await fs.access(paths.lock).then(()=>true,()=>false)}),state=>!state.locked,'idle release');
 const updated=bridge(dataDir);clients.push(updated);
 const after=await updated.call('hello',{protocolVersion:3,apiVersion:1});pids.add(after.pid);assert.equal(after.version,VERSION);assert.notEqual(after.pid,before.pid);
 const restored=await updated.call('session.read',{sessionId:'preserved'});assert.equal(restored.title,'Retained through upgrade');assert.equal(restored.status,'idle');
});

test('automatic App handover waits for a real command, upgrades an unknown legacy API and preserves its data', {timeout:45000}, async t => {
 const root=await fs.mkdtemp(path.join(os.tmpdir(),'agentgo-auto-upgrade-e2e-'));
 const dataDir=path.join(root,'data'),release=path.join(root,'release'),evidence=path.join(root,'completed');
 const source=fileURLToPath(new URL('../../packages/remote/src',import.meta.url));
 const clients=[],pids=new Set();let disposed=false,prepared=0,active,oldCli,newCli,signalWait;
 const waiting=new Promise(resolve=>{signalWait=resolve;});
 for(const [name,version,digest] of [['old-release','0.1.1','b'],['new-release',VERSION,'a']]) {
  const directory=path.join(root,name),remote=path.join(directory,'packages/remote');
  await fs.mkdir(remote,{recursive:true});await fs.cp(source,path.join(remote,'src'),{recursive:true});
  await fs.copyFile(fileURLToPath(new URL('../../packages/remote/package.json',import.meta.url)),path.join(remote,'package.json'));
  await fs.symlink(fileURLToPath(new URL('../../packages/remote/node_modules',import.meta.url)),path.join(remote,'node_modules'),'dir');
  await fs.cp(fileURLToPath(new URL('../../plugins',import.meta.url)),path.join(directory,'plugins'),{recursive:true,
   filter:value=>!value.split(path.sep).some(part=>['.venv','__pycache__'].includes(part))&&!/\/packages\/(web-access|agent-browser)\/node_modules(?:\/|$)/.test(value)});
  await fs.writeFile(path.join(directory,'.ready'),digest.repeat(64));
  const cliPath=path.join(remote,'src/cli.mjs');
  if(name==='old-release') {
   // Synthetic legacy metadata; no old session-format translation is used by the App policy.
   const daemonFile=path.join(remote,'src/daemon.mjs'),text=await fs.readFile(daemonFile,'utf8');
   await fs.writeFile(daemonFile,text.replace("export const VERSION = '"+VERSION+"';","export const VERSION = '"+version+"';")
    .replace('apiVersion:API_VERSION,inspectionOnly:inspected','apiVersion:undefined,inspectionOnly:inspected'));
   oldCli=cliPath;
  }else newCli=cliPath;
 }
 t.after(async()=>{
  disposed=true;await fs.writeFile(release,'release').catch(()=>{});
  try {const cleanup=bridge(dataDir,newCli);clients.push(cleanup);
   const hello=await cleanup.call('hello',{protocolVersion:3,apiVersion:1});pids.add(hello.pid);
   await until(async()=>({busy:(await cleanup.call('command.read',{jobId:'surviving-command'})).commandJob.status==='running'}),s=>!s.busy,'command cleanup');
   await cleanup.call('server.shutdownIfIdle',{maintenance:true,expectedPid:hello.pid});
  }catch{for(const pid of pids)try{process.kill(pid,'SIGTERM');}catch{}}
  for(const client of clients)client.close();await delay(150);await fs.rm(root,{recursive:true,force:true});
 });
 const previous=bridge(dataDir,oldCli);clients.push(previous);
 const before=await previous.call('hello',{protocolVersion:3,apiVersion:1});pids.add(before.pid);assert.equal(before.apiVersion,undefined);
 await previous.call('session.resume',{sessionId:'preserved',cwd:root,title:'Keep this conversation'});
 const quote=value=>"'"+value.replace(/'/g,"'\\''")+"'";
 await previous.call('command.start',{jobId:'surviving-command',sourceSessionId:'global',cwd:root,
  command:'while [ ! -f '+quote(release)+" ]; do sleep 0.05; done; printf 'finished\\n' >> "+quote(evidence)+'; printf completed'});
 const desired={version:VERSION,sha256:'a'.repeat(64),command:'new'};
 const {connectRemoteAgent}=loadEts('entry/src/main/ets/core/agent/RemoteAgentConnection.ets',{}, {setTimeout,clearTimeout});
 const rpcCalls=[];
 const operation=connectRemoteAgent({async cached(){return undefined;},async discover(){return {...desired,command:'probe',probeOnly:true};},
  async prepare(){prepared++;return {...desired};}}, {}, {
   async attach(installation){active=bridge(dataDir,installation.command==='probe'?oldCli:newCli);clients.push(active);
    const hello=await active.call('hello',{protocolVersion:3,apiVersion:1});pids.add(hello.pid);return hello;},
   async request(method,params){rpcCalls.push(method);return active.call(method,params);},
   release(){active?.close();},missing(){return false;},active(){return !disposed;},
   progress(resource){if(resource.id.endsWith('agent_runtime_update_wait'))signalWait();}
  });
 await Promise.race([waiting,operation.then(()=>{throw Error('Update did not wait for the running command');})]);
 assert.equal((await previous.call('hello',{protocolVersion:3,apiVersion:1})).pid,before.pid);
 assert.ok(['preparing','running'].includes((await previous.call('command.read',{jobId:'surviving-command'})).commandJob.status));
 await fs.writeFile(release,'release');await operation;
 const after=await active.call('hello',{protocolVersion:3,apiVersion:1});assert.equal(after.version,VERSION);assert.notEqual(after.pid,before.pid);
 assert.equal((await active.call('session.read',{sessionId:'preserved'})).title,'Keep this conversation');
 const job=(await active.call('command.read',{jobId:'surviving-command'})).commandJob;
 assert.equal(job.status,'completed');assert.equal(job.output,'completed');assert.equal(await fs.readFile(evidence,'utf8'),'finished\n');
 assert.equal(prepared,1);assert.ok(rpcCalls.includes('server.shutdownIfIdle'));
 assert.ok(rpcCalls.every(method=>['hello','server.prepareUpdate','server.updateStatus','session.list','server.shutdownIfIdle'].includes(method)));
});

test('real remote worker edits in place, excludes the replaced round, and continues a stopped task', {timeout:45000}, async t => {
 const root=await fs.mkdtemp(path.join(os.tmpdir(),'agentgo-edit-e2e-')), dataDir=path.join(root,'data');
 const bodies=[];let daemonPid,client,hold;
 const server=http.createServer(async(req,res)=>{
  const chunks=[];for await(const chunk of req)chunks.push(chunk);const body=JSON.parse(Buffer.concat(chunks));bodies.push(body);
  res.writeHead(200,{'content-type':'text/event-stream'});sse(res,{role:'assistant'});
  if(JSON.stringify(body.messages.at(-1)?.content).includes('interrupt this')){sse(res,{content:'partial work'});hold=res;return;}
  sse(res,{content:'answer '+bodies.length});sse(res,{},'stop');res.end('data: [DONE]\n\n');
 });
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 t.after(async()=>{
  hold?.destroy();server.closeAllConnections();await new Promise(resolve=>server.close(resolve));
  try{await client.call('server.shutdownIfIdle',{maintenance:true,expectedPid:daemonPid});}catch{if(daemonPid)try{process.kill(daemonPid,'SIGTERM');}catch{}}
  client?.close();await delay(150);await fs.rm(root,{recursive:true,force:true});
 });
 client=bridge(dataDir);daemonPid=(await client.call('hello',{protocolVersion:3,apiVersion:1})).pid;
 await client.call('session.resume',{sessionId:'same-task',cwd:root});
 const base={sessionId:'same-task',model:{provider:'deepseek',modelId:'deepseek-flash',baseUrl:'http://127.0.0.1:'+server.address().port+'/v1'},credential:{apiKey:fakeKey}};
 async function run(requestId,prompt,extra={}){const accepted=await client.call('run.start',{...base,requestId,prompt,...extra});const snapshot=await until(()=>client.call('session.read',{sessionId:'same-task'}),s=>s.status==='idle'&&!s.activeRunId,'edit completion');return {accepted,snapshot};}
 await run('first','keep');const old=await run('second','replace');
 const replaceEntryId=old.snapshot.messages.filter(m=>m.role==='user').at(-1).piEntryId;
 const edited=await run('edit','changed',{replaceEntryId});
 assert.deepEqual(edited.snapshot.messages.filter(m=>m.role==='user').map(m=>m.text),['keep','changed']);
 assert.equal(edited.snapshot.messages.length,4);assert.ok(!JSON.stringify(bodies.at(-1).messages).includes('answer 2'));
 assert.equal((await client.call('run.start',{...base,requestId:'edit',prompt:'changed',replaceEntryId})).duplicate,true);assert.equal(bodies.length,3);
 const active=await client.call('run.start',{...base,requestId:'stop-me',prompt:'interrupt this'});
 await until(async()=>({ready:!!hold}),state=>state.ready,'partial response');
 const draining=await client.call('server.prepareUpdate',{maintenance:true,expectedPid:daemonPid,targetVersion:'9.0.0'});
 assert.equal(draining.runtimeUpdate.blockedSessions[0].sessionId,'same-task');
 await client.call('run.stop',{sessionId:'same-task',runId:active.runId});
 const stopped=await until(()=>client.call('session.read',{sessionId:'same-task'}),s=>!s.activeRunId,'stop');
 assert.equal(stopped.status,'interrupted');
 // Releasing this connection's drain lease must allow an explicit new continuation, never a replay.
 await client.call('hello',{protocolVersion:3,apiVersion:1});
 const continued=await run('continue','continue unfinished work');
 assert.equal(continued.snapshot.messages.filter(m=>m.role==='user').length,4);
 assert.ok(JSON.stringify(bodies.at(-1).messages).includes('interrupt this'));
 assert.ok(!JSON.stringify(bodies.at(-1).messages.filter(message=>message.role==='user')).includes('replace'));
 const navigation=await client.call('session.navigation',{sessionId:'same-task'});assert.ok(!JSON.stringify(navigation).includes('answer 2'));
});
