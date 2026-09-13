import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import {spawn} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {runtimePaths} from '../../remote/src/paths.mjs';
import {VERSION} from '../../remote/src/daemon.mjs';
const cli=process.env.NERVLET_E2E_CLI || fileURLToPath(new URL('../../remote/src/cli.mjs',import.meta.url));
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
  pending.set(id,{resolve,reject,timer});child.stdin.write(JSON.stringify({v:1,id,method,params})+'\n');
 });},close(){child.kill('SIGTERM');}};
}
async function until(read,predicate,description){
 const deadline=Date.now()+20000;let value;
 while(Date.now()<deadline){value=await read();if(predicate(value))return value;
  if(value.status==='failed'||value.status==='interrupted')throw Error(description+': '+JSON.stringify(value.lastError));
  await delay(60);
 }throw Error('Timed out: '+description+' '+JSON.stringify(value));
}
function sse(response,delta,finishReason=null){response.write('data: '+JSON.stringify({id:'controlled-completion',object:'chat.completion.chunk',created:1,model:'deepseek-v4-flash',choices:[{index:0,delta,finish_reason:finishReason}]})+'\n\n');}
test('actual Pi worker resumes atomically after bridge detach and executes a write only after approval',{timeout:60000},async t=>{
 const root=await fs.mkdtemp(path.join(os.tmpdir(),'nervlet-e2e-'));const dataDir=path.join(root,'data'),project=path.join(root,'project');await fs.mkdir(project);
 let requests=0,daemonPid;const clients=[];
 const server=http.createServer(async(request,response)=>{
  if(new URL(request.url,'http://localhost').pathname==='/v1/models'){response.setHeader('content-type','application/json');response.end(JSON.stringify({data:[{id:'deepseek-v4-flash'}]}));return;}
  if(request.url!=='/v1/chat/completions'){response.writeHead(404);response.end();return;}
  const chunks=[];for await(const chunk of request)chunks.push(chunk);
  const body=JSON.parse(Buffer.concat(chunks));assert.equal(request.headers.authorization,'Bearer '+fakeKey);assert.equal(body.model,'deepseek-v4-flash');
  requests++;response.writeHead(200,{'content-type':'text/event-stream','cache-control':'no-cache'});
  sse(response,{role:'assistant'});
  if(requests===1){sse(response,{tool_calls:[{index:0,id:'controlled-write',type:'function',function:{name:'write',arguments:JSON.stringify({path:'approved.txt',content:'written only after approval\n'})}}]});sse(response,{},'tool_calls');}
  else {sse(response,{content:'Created approved.txt. '+fakeKey});sse(response,{},'stop');}
  response.end('data: [DONE]\n\n');
 });
 await new Promise((resolve,reject)=>{server.once('error',reject);server.listen(0,'127.0.0.1',resolve);});
 t.after(async()=>{
  try{const cleanup=bridge(dataDir);clients.push(cleanup);await cleanup.call('hello',{protocolVersion:1});
   const state=await cleanup.call('session.read',{sessionId:'e2e-task'});
   if(state.activeRunId){await cleanup.call('run.stop',{sessionId:'e2e-task',runId:state.activeRunId});await until(()=>cleanup.call('session.read',{sessionId:'e2e-task'}),s=>!s.activeRunId,'cleanup');}
   await cleanup.call('server.shutdownIfIdle');
  }catch{if(daemonPid)try{process.kill(daemonPid,'SIGTERM');}catch{}}
  for(const client of clients)client.close();server.closeAllConnections();await new Promise(resolve=>server.close(resolve));
  await delay(150);await fs.rm(root,{recursive:true,force:true});
 });
 const first=bridge(dataDir);clients.push(first);const hello=await first.call('hello',{protocolVersion:1});daemonPid=hello.pid;assert.equal(hello.sdkReady,true);
 assert.ok(hello.capabilities.includes('sessions.resume'));
 await first.call('session.resume',{sessionId:'e2e-task',cwd:project,projectId:'test-project',title:'Controlled E2E'});
 assert.deepEqual(first.events,[]);
 const model={provider:'deepseek',modelId:'deepseek-v4-flash',baseUrl:'http://127.0.0.1:'+server.address().port+'/v1'};
 const checked=await first.call('credentials.check',{model,credential:{apiKey:fakeKey}});assert.equal(checked.modelAvailable,true);
 const accepted=await first.call('run.start',{sessionId:'e2e-task',requestId:'one-write',prompt:'Create approved.txt in the project with the requested content.',model,credential:{apiKey:fakeKey}});
 assert.equal(accepted.accepted,true);first.close();
 // A new CLI bridge reconnects to the daemon created by the now-closed first bridge.
 const second=bridge(dataDir);clients.push(second);const after=await second.call('hello',{protocolVersion:1});assert.equal(after.pid,daemonPid);
 const waiting=await until(()=>second.call('session.read',{sessionId:'e2e-task'}),s=>s.status==='waiting_approval','actual SDK tool approval');
 assert.equal(waiting.approvals.length,1);assert.equal(waiting.approvals[0].toolName,'write');
 await assert.rejects(fs.access(path.join(project,'approved.txt')),{code:'ENOENT'});
 const resumed=await second.call('session.resume',{sessionId:'e2e-task',cwd:project});
 assert.equal(resumed.snapshot.approvals[0].approvalId,waiting.approvals[0].approvalId);
 assert.equal(resumed.snapshot.activeRunId,accepted.runId);assert.deepEqual(second.events,[]);
 assert.equal(requests,1,'resume does not restart model generation or tool execution');
 const duplicate=await second.call('run.lookup',{sessionId:'e2e-task',requestId:'one-write'});assert.equal(duplicate.runId,accepted.runId);
 await second.call('approval.respond',{sessionId:'e2e-task',runId:accepted.runId,approvalId:waiting.approvals[0].approvalId,decision:'allow'});
 const finished=await until(()=>second.call('session.read',{sessionId:'e2e-task'}),s=>s.status==='idle'&&!s.activeRunId,'actual SDK completion');
 assert.equal(await fs.readFile(path.join(project,'approved.txt'),'utf8'),'written only after approval\n');
 assert.equal(requests,2);assert.ok(finished.messages.some(m=>m.role==='assistant'&&m.text.includes('Created approved.txt')));
 assert.equal(JSON.stringify(finished).includes(fakeKey),false);
 async function inspect(directory){for(const entry of await fs.readdir(directory,{withFileTypes:true})){const file=path.join(directory,entry.name);if(entry.isDirectory())await inspect(file);else if(entry.isFile())assert.equal((await fs.readFile(file,'utf8')).includes(fakeKey),false,'secret persisted: '+entry.name);}}
 await inspect(dataDir);
});

test('an old-version idle daemon is replaced through the existing shutdown gate without losing sessions',{timeout:20000},async t=>{
 const root=await fs.mkdtemp(path.join(os.tmpdir(),'nervlet-upgrade-e2e-'));
 const dataDir=path.join(root,'data'),oldSrc=path.join(root,'old-release','src');
 // A separate CLI/daemon fixture advertises the previous release version. It
 // exercises real sockets, locks and processes rather than mocking the upgrade RPC.
 await fs.cp(path.dirname(fileURLToPath(new URL('../../remote/src/cli.mjs',import.meta.url))),oldSrc,{recursive:true});
 const daemonFile=path.join(oldSrc,'daemon.mjs');const daemonSource=await fs.readFile(daemonFile,'utf8');
 assert.ok(daemonSource.includes("export const VERSION = '"+VERSION+"';"));
 await fs.writeFile(daemonFile,daemonSource.replace("export const VERSION = '"+VERSION+"';","export const VERSION = '0.1.1';"));
 const paths=runtimePaths(dataDir),clients=[],pids=new Set();
 t.after(async()=>{
  try{const cleanup=bridge(dataDir);clients.push(cleanup);const hello=await cleanup.call('hello',{protocolVersion:1});pids.add(hello.pid);await cleanup.call('server.shutdownIfIdle');
   await until(async()=>({locked:await fs.access(paths.lock).then(()=>true,()=>false)}),state=>!state.locked,'upgrade cleanup');
  }catch{for(const pid of pids)try{process.kill(pid,'SIGTERM');}catch{}}
  for(const client of clients)client.close();await delay(100);await fs.rm(root,{recursive:true,force:true});
 });
 const old=bridge(dataDir,path.join(oldSrc,'cli.mjs'));clients.push(old);
 const before=await old.call('hello',{protocolVersion:1});pids.add(before.pid);assert.equal(before.version,'0.1.1');
 await old.call('session.ensure',{sessionId:'preserved',cwd:root,title:'Retained through upgrade'});
 // Installing a new release alone does not replace the existing daemon.
 const attached=bridge(dataDir);clients.push(attached);
 const stale=await attached.call('hello',{protocolVersion:1});assert.equal(stale.pid,before.pid);assert.equal(stale.version,'0.1.1');assert.notEqual(stale.version,VERSION);
 assert.ok(stale.capabilities.includes('upgrade.idle'));
 assert.equal((await attached.call('server.shutdownIfIdle')).stopping,true);
 await until(async()=>({locked:await fs.access(paths.lock).then(()=>true,()=>false)}),state=>!state.locked,'idle release');
 const updated=bridge(dataDir);clients.push(updated);
 const after=await updated.call('hello',{protocolVersion:1});pids.add(after.pid);assert.equal(after.version,VERSION);assert.notEqual(after.pid,before.pid);
 const restored=await updated.call('session.read',{sessionId:'preserved'});assert.equal(restored.title,'Retained through upgrade');assert.equal(restored.status,'idle');
});
