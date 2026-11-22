import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import net from 'node:net';
import {EventEmitter} from 'node:events';
import {startDaemon} from '../src/daemon.mjs';
import {JsonLineDecoder} from '../src/jsonl.mjs';
import {nativeHistory} from './native-history-fixture.mjs';
class Child extends EventEmitter{sent=[];send(m,callback){this.sent.push(m);callback?.();}kill(){this.emit('exit',0);}}

test('the socket exposes full-history navigation and around jumps without executing a worker',{timeout:10000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-navigation-rpc-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));let workers=0;
 const daemon=await startDaemon({dataDir:root,runOptions:{sdkReady:()=>true,workerFactory:()=>{workers++;return new Child();}}});t.after(()=>daemon.close());
 const client=await connect(daemon.paths.socket);t.after(()=>client.socket.destroy());
 const hello=await client.call('hello',{protocolVersion:3,apiVersion:1});assert.ok(hello.capabilities.includes('session.navigation'));assert.ok(hello.capabilities.includes('session.changes'));
 await client.call('session.resume',{sessionId:'long',cwd:root});const native=nativeHistory(daemon.store.directory('long'),root),ids=[];
 for(let i=0;i<70;i++){ids.push(native.user('Question '+i));native.assistant([{type:'text',text:'Answer '+i}]);}
 native.append('custom',{customType:'agentgo.turn-changes',data:{turnId:ids.at(-1),root,state:'completed',files:[{path:'file.txt',previousPath:'',status:'M',added:1,removed:1,binary:false}]}});
 const before=fs.readFileSync(native.file),recent=await client.call('session.history',{sessionId:'long'});
 assert.ok(recent.snapshot.history.before);assert.equal(recent.snapshot.messages.length,40);
 const first=await client.call('session.navigation',{sessionId:'long',limit:5});assert.equal(first.navigation.total,70);
 assert.deepEqual(first.navigation.anchors.map(anchor=>anchor.piEntryId),ids.slice(0,5));
 const rest=await client.call('session.navigation',{sessionId:'long',offset:5,revision:first.navigation.revision});
 assert.equal(rest.navigation.hasMore,false);assert.equal(rest.navigation.anchors.at(-1).piEntryId,ids.at(-1));
 const jumped=await client.call('session.history',{sessionId:'long',around:ids[20],limit:10});
 assert.ok(jumped.snapshot.messages.some(message=>message.piEntryId===ids[20]));assert.ok(jumped.snapshot.history.before&&jumped.snapshot.history.after);
 const changes=(await client.call('session.changes',{sessionId:'long'})).changes;
 assert.equal(changes.turnId,ids.at(-1));assert.equal(changes.fileCount,1);assert.equal(changes.files[0].path,'file.txt');
 assert.equal((await client.call('session.changes',{sessionId:'long',turnId:ids[0]})).changes.state,'unavailable');
 await assert.rejects(client.call('session.changes',{sessionId:'long',turnId:'missing'}),{code:'TURN_NOT_FOUND'});
 assert.equal(workers,0);assert.deepEqual(fs.readFileSync(native.file),before);
});
async function connect(socketPath){
 const socket=net.createConnection(socketPath);await new Promise((resolve,reject)=>{socket.once('connect',resolve);socket.once('error',reject);});
 const pending=new Map(),events=[],frames=[];let next=0;
 socket.on('data',data=>decoder.push(data));
 socket.on('error',()=>{});
 const decoder=new JsonLineDecoder(frame=>{frames.push(frame);if(frame.event)events.push(frame.event);else{const item=pending.get(frame.id);if(item){pending.delete(frame.id);frame.error?item.reject(Object.assign(Error(frame.error.message),frame.error)):item.resolve(frame.result);}}},()=>{});
 return {socket,events,frames,call(method,params={},v=3){return new Promise((resolve,reject)=>{const id=String(++next);pending.set(id,{resolve,reject});socket.write(JSON.stringify({v,id,method,params})+'\n');});}};
}
test('v1 peers and the removed ensure RPC are rejected without creating a session',{timeout:10000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-protocol-v2-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const daemon=await startDaemon({dataDir:root});t.after(()=>daemon.close());
 const client=await connect(daemon.paths.socket);t.after(()=>client.socket.destroy());
 await assert.rejects(client.call('hello',{protocolVersion:1},1),{code:'PROTOCOL_MISMATCH'});
 await assert.rejects(client.call('hello',{protocolVersion:1}),{code:'PROTOCOL_MISMATCH'});
 await assert.rejects(client.call('session.resume',{sessionId:'old',cwd:root}),{code:'HANDSHAKE_REQUIRED'});
 assert.equal((await client.call('hello',{protocolVersion:3,apiVersion:1})).protocolVersion,3);
 await assert.rejects(client.call('session.ensure',{sessionId:'old',cwd:root}),{code:'METHOD_NOT_FOUND'});
 assert.deepEqual(daemon.store.list(),[]);assert.equal(fs.existsSync(daemon.store.directory('old')),false);
});

test('legacy or incompatible clients cannot initialize or close a service used by another device',{timeout:10000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-shared-service-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const daemon=await startDaemon({dataDir:root});t.after(()=>daemon.close());
 const first=await connect(daemon.paths.socket);t.after(()=>first.socket.destroy());
 const hello=await first.call('hello',{protocolVersion:3,apiVersion:1});assert.equal(hello.apiVersion,1);
 assert.ok(hello.capabilities.includes('maintenance.idle'));assert.ok(!hello.capabilities.includes('upgrade.idle'));
 await first.call('session.resume',{sessionId:'preserved',cwd:root});
 const second=await connect(daemon.paths.socket);t.after(()=>second.socket.destroy());
 for(const apiVersion of [undefined,0,2,'1']) {
  await assert.rejects(second.call('hello',{protocolVersion:3,apiVersion}),{code:'CLIENT_API_MISMATCH'});
  await assert.rejects(second.call('server.shutdownIfIdle'),{code:'HANDSHAKE_REQUIRED'});
  assert.equal((await first.call('session.list')).sessions[0].sessionId,'preserved');
 }
 await second.call('hello',{protocolVersion:3,apiVersion:1});
 for(const params of [{},{maintenance:true},{maintenance:true,expectedPid:0},{maintenance:false,expectedPid:process.pid}])
  await assert.rejects(second.call('server.shutdownIfIdle',params),{code:'MAINTENANCE_REQUIRED'});
 await second.call('session.resume',{sessionId:'preserved',cwd:root});
 // An unsuccessful repeated handshake revokes only its own initialization and event subscriptions.
 await assert.rejects(second.call('hello',{protocolVersion:3,apiVersion:2}),{code:'CLIENT_API_MISMATCH'});
 await assert.rejects(second.call('session.list'),{code:'HANDSHAKE_REQUIRED'});
 await second.call('hello',{protocolVersion:3,apiVersion:1});
 await assert.rejects(second.call('hello',{protocolVersion:3,apiVersion:1},1),{code:'PROTOCOL_MISMATCH'});
 await assert.rejects(second.call('session.list'),{code:'HANDSHAKE_REQUIRED'});
 assert.equal((await first.call('hello',{protocolVersion:3,apiVersion:1})).pid,hello.pid);
 daemon.store.append('preserved',null,'message.delta',{messageId:'visible',delta:'Other devices keep receiving output',contentIndex:0,contentType:'text'});
 assert.equal((await first.call('session.read',{sessionId:'preserved'})).status,'idle');
 assert.equal(first.events.length,1);assert.equal(second.events.length,0);
});

test('phone transport detach preserves worker; reconnect reads the bounded live tail and shutdown requires idle',{timeout:10000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-daemon-test-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));const children=[];
 const daemon=await startDaemon({dataDir:root,runOptions:{sdkReady:()=>true,workerFactory:()=>{const child=new Child();children.push(child);return child;}}});
 t.after(()=>daemon.close());
 const first=await connect(daemon.paths.socket);t.after(()=>first.socket.destroy());
 await assert.rejects(first.call('session.list'),{code:'HANDSHAKE_REQUIRED'});await first.call('hello',{protocolVersion:3,apiVersion:1});
 await first.call('session.resume',{sessionId:'task-1',cwd:root,title:'test'});
 await first.call('session.subscribe',{sessionId:'task-1',afterSeq:0});
 const run=await first.call('run.start',{sessionId:'task-1',requestId:'id-1',prompt:'inspect',model:{provider:'deepseek',modelId:'deepseek-flash'},credential:{apiKey:'unused-test-only-key'}});
 first.socket.destroy();assert.equal(daemon.runs.active.size,1);
 children[0].emit('message',{type:'event',eventType:'message.delta',data:{messageId:'answer',delta:'persisted while offline',contentIndex:0,contentType:'text'}});
 children[0].emit('message',{type:'event',eventType:'tool.started',data:{toolCallId:'tool-1',toolName:'bash',input:{command:'pwd'}}});
 const second=await connect(daemon.paths.socket);t.after(()=>second.socket.destroy());await second.call('hello',{protocolVersion:3,apiVersion:1});
 const replay=await second.call('session.subscribe',{sessionId:'task-1',afterSeq:1});assert.equal(replay.replayed,undefined);assert.equal(replay.snapshot.status,'running');assert.equal(replay.snapshot.messages.find(message=>message.id==='answer').text,'persisted while offline');
 assert.equal(replay.snapshot.messages.find(message=>message.id==='tool-'+run.runId+'-tool-1').content[0].status,'running');
 assert.deepEqual(second.events,[]);await assert.rejects(second.call('server.shutdownIfIdle',{maintenance:true,expectedPid:process.pid}),{code:'UPGRADE_BUSY'});
 await assert.rejects(second.call('approval.respond',{sessionId:'task-1'}),{code:'METHOD_NOT_FOUND'});
 children[0].emit('message',{type:'end'});children[0].emit('exit',0);
 assert.equal((await second.call('server.shutdownIfIdle',{maintenance:true,expectedPid:process.pid})).stopping,true);
 await daemon.close();assert.equal(fs.existsSync(daemon.paths.socket),false);
});


test('atomic resume creates and reuses a session without replay, credentials or a worker',{timeout:10000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-resume-test-'));
 t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 let workerStarts=0,credentialChecks=0;
 const daemon=await startDaemon({dataDir:root,check:()=>{credentialChecks++;throw Error('unexpected credential check');},runOptions:{sdkReady:()=>true,workerFactory:()=>{workerStarts++;return new Child();}}});
 t.after(()=>daemon.close());
 const client=await connect(daemon.paths.socket);t.after(()=>client.socket.destroy());
 await assert.rejects(client.call('session.resume',{sessionId:'resumed',cwd:root}),{code:'HANDSHAKE_REQUIRED'});
 const hello=await client.call('hello',{protocolVersion:3,apiVersion:1});assert.ok(hello.capabilities.includes('sessions.resume'));assert.ok(hello.capabilities.includes('credentials.oauth.openai-codex'));assert.ok(!hello.capabilities.includes('credentials.oauth.openai'));
 const params={sessionId:'resumed',cwd:root,projectId:'project-1',title:'One history transfer'};
 const first=await client.call('session.resume',params);
 assert.deepEqual(Object.keys(first),['snapshot']);assert.equal(first.snapshot.latestSeq,1);
 assert.equal(first.snapshot.projectId,'project-1');assert.equal(first.snapshot.title,'One history transfer');
 assert.deepEqual(first.snapshot.messages,[]);assert.equal(first.snapshot.status,'idle');
 assert.deepEqual(client.events,[],'session.created is already contained in the initial snapshot');
 const second=await client.call('session.resume',params);assert.deepEqual(second,first);
 const elsewhere=path.join(root,'other');fs.mkdirSync(elsewhere);
 await assert.rejects(client.call('session.resume',{...params,cwd:elsewhere}),{code:'SESSION_CONFLICT'});
 assert.equal(daemon.store.snapshot('resumed').latestSeq,1);assert.equal(workerStarts,0);assert.equal(credentialChecks,0);
 assert.deepEqual(client.events,[]);assert.equal(client.frames.filter(frame=>frame.result?.snapshot).length,2,'one snapshot for each explicit resume');
});

test('atomic resume sends its snapshot before the next microtask event and never loses the boundary update',{timeout:10000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-resume-boundary-'));
 t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const daemon=await startDaemon({dataDir:root});t.after(()=>daemon.close());
 const client=await connect(daemon.paths.socket);t.after(()=>client.socket.destroy());
 await client.call('hello',{protocolVersion:3,apiVersion:1});
 const originalEnsure=daemon.store.ensure.bind(daemon.store);
 // Simulate worker output queued during restoration. An await in the handler
 // would let this run before attachment or before the baseline response.
 daemon.store.ensure=params=>{
  const snapshot=originalEnsure(params);
  queueMicrotask(()=>daemon.store.append(params.sessionId,null,'message.delta',{messageId:'boundary',delta:'arrived after snapshot',contentIndex:0,contentType:'text'}));
  return snapshot;
 };
 const resumed=await client.call('session.resume',{sessionId:'boundary-session',cwd:root});
 const current=await client.call('session.read',{sessionId:'boundary-session'});
 assert.equal(resumed.snapshot.latestSeq,1);assert.deepEqual(resumed.snapshot.messages,[]);
 assert.deepEqual(client.events.map(event=>event.seq),[2]);assert.equal(current.latestSeq,2);
 assert.equal(current.messages[0].text,'arrived after snapshot');
 const snapshotIndex=client.frames.findIndex(frame=>frame.result?.snapshot);
 const eventIndex=client.frames.findIndex(frame=>frame.event);
 assert.ok(snapshotIndex>=0&&eventIndex>snapshotIndex,'baseline is written before the live event');
 assert.equal(client.frames.filter(frame=>frame.result?.snapshot).length,1);
});

test('atomic reconnect preserves a running task, offline output and tool progress without restarting work',{timeout:10000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-resume-active-'));
 t.after(()=>fs.rmSync(root,{recursive:true,force:true}));const children=[];
 const daemon=await startDaemon({dataDir:root,runOptions:{sdkReady:()=>true,workerFactory:()=>{const child=new Child();children.push(child);return child;}}});
 t.after(()=>daemon.close());
 const toolStarts=[];const collect=event=>{if(event.type==='tool.started')toolStarts.push(event);};
 daemon.store.on('event',collect);t.after(()=>daemon.store.off('event',collect));
 const params={sessionId:'active-session',cwd:root,title:'Resume existing work'};
 const first=await connect(daemon.paths.socket);t.after(()=>first.socket.destroy());await first.call('hello',{protocolVersion:3,apiVersion:1});
 await first.call('session.resume',params);
 const accepted=await first.call('run.start',{sessionId:params.sessionId,requestId:'unique-prompt',prompt:'inspect',model:{provider:'deepseek',modelId:'deepseek-flash'},credential:{apiKey:'unused-test-only-key'}});
 first.socket.destroy();assert.equal(daemon.runs.active.size,1);
 children[0].emit('message',{type:'event',eventType:'message.delta',data:{messageId:'answer',delta:'continued offline',contentIndex:0,contentType:'text'}});
 children[0].emit('message',{type:'event',eventType:'tool.started',data:{toolCallId:'tool',toolName:'bash',input:{command:'pwd'}}});
 const second=await connect(daemon.paths.socket);t.after(()=>second.socket.destroy());await second.call('hello',{protocolVersion:3,apiVersion:1});
 const restored=await second.call('session.resume',params);
 assert.equal(restored.snapshot.status,'running');assert.equal(restored.snapshot.activeRunId,accepted.runId);
 assert.equal(restored.snapshot.latestSeq,4);assert.equal(restored.snapshot.messages.find(message=>message.id==='answer').text,'continued offline');
 assert.deepEqual(restored.snapshot.messages.find(message=>message.id==='tool-'+accepted.runId+'-tool').content[0],{type:'toolCall',toolCallId:'tool',toolName:'bash',status:'running',input:'{"command":"pwd"}',startedAt:toolStarts[0].time});
 assert.deepEqual(second.events,[]);
 assert.equal(children.length,1);assert.equal(children[0].sent.filter(item=>item.type==='start').length,1);
 const again=await second.call('session.resume',params);assert.deepEqual(again,restored);
 assert.equal((await second.call('run.lookup',{sessionId:params.sessionId,requestId:'unique-prompt'})).runId,accepted.runId);
 await assert.rejects(second.call('server.shutdownIfIdle',{maintenance:true,expectedPid:process.pid}),{code:'UPGRADE_BUSY'});
 children[0].emit('message',{type:'event',eventType:'tool.completed',data:{toolCallId:'tool',toolName:'bash',text:root,isError:false}});
 children[0].emit('message',{type:'event',eventType:'message.delta',data:{messageId:'answer',delta:' and resumed',contentIndex:0,contentType:'text'}});
 children[0].emit('message',{type:'end'});children[0].emit('exit',0);
 const completed=await second.call('session.read',{sessionId:params.sessionId});
 assert.equal(completed.status,'idle');assert.equal(completed.messages.find(message=>message.id==='answer').text,'continued offline and resumed');
 assert.equal(completed.messages.find(message=>message.id==='tool-'+accepted.runId+'-tool').content[0].status,'completed');
 assert.equal(completed.messages.find(message=>message.id==='tool-'+accepted.runId+'-tool').content[0].output,root);
 assert.equal(completed.messages.find(message=>message.id==='tool-'+accepted.runId+'-tool').content[0].startedAt,toolStarts[0].time);
 assert.deepEqual(second.events.map(event=>event.seq),[5,6,7,8]);
 assert.deepEqual(children[0].sent.map(item=>item.type),['start']);
 assert.equal(children.length,1);assert.equal(daemon.runs.active.size,0);
});


test('one connection can resume separate project sessions and detach one without affecting the other',{timeout:10000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-resume-projects-'));
 t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const daemon=await startDaemon({dataDir:root});t.after(()=>daemon.close());
 const client=await connect(daemon.paths.socket);t.after(()=>client.socket.destroy());await client.call('hello',{protocolVersion:3,apiVersion:1});
 const firstDir=path.join(root,'first'),secondDir=path.join(root,'second');fs.mkdirSync(firstDir);fs.mkdirSync(secondDir);
 await client.call('session.resume',{sessionId:'first-project',cwd:firstDir,projectId:'first'});
 await client.call('session.resume',{sessionId:'second-project',cwd:secondDir,projectId:'second'});
 daemon.store.append('first-project',null,'message.delta',{messageId:'first-answer',delta:'first output',contentIndex:0,contentType:'text'});
 daemon.store.append('second-project',null,'message.delta',{messageId:'second-answer',delta:'second output',contentIndex:0,contentType:'text'});
 await client.call('session.read',{sessionId:'second-project'});
 assert.deepEqual(client.events.map(event=>[event.sessionId,event.seq]),[['first-project',2],['second-project',2]]);
 await client.call('session.unsubscribe',{sessionId:'first-project'});
 daemon.store.append('first-project',null,'message.delta',{messageId:'first-answer',delta:' while detached',contentIndex:0,contentType:'text'});
 daemon.store.append('second-project',null,'message.delta',{messageId:'second-answer',delta:' still connected',contentIndex:0,contentType:'text'});
 const second=await client.call('session.read',{sessionId:'second-project'});
 assert.deepEqual(client.events.map(event=>[event.sessionId,event.seq]),[['first-project',2],['second-project',2],['second-project',3]]);
 const restored=await client.call('session.resume',{sessionId:'first-project',cwd:firstDir});
 assert.equal(restored.snapshot.messages[0].text,'first output while detached');
 assert.equal(second.messages[0].text,'second output still connected');
 assert.equal(client.events.length,3,'resuming one project does not replay either project history');
});


test('permanent session deletion removes Pi history, protects project files and prevents recreation',{timeout:10000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-delete-test-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const cwd=path.join(root,'project');fs.mkdirSync(cwd);fs.writeFileSync(path.join(cwd,'code.ts'),'keep');
 const daemon=await startDaemon({dataDir:path.join(root,'data')});t.after(()=>daemon.close());
 const client=await connect(daemon.paths.socket);t.after(()=>client.socket.destroy());
 const hello=await client.call('hello',{protocolVersion:3,apiVersion:1});assert.ok(hello.capabilities.includes('session.delete'));
 const params={sessionId:'delete-me',projectId:'project-1',cwd};await client.call('session.resume',params);
 const dir=daemon.store.directory(params.sessionId);fs.mkdirSync(path.join(dir,'pi'));fs.writeFileSync(path.join(dir,'pi','history.jsonl'),'private history');
 await client.call('session.resume',{sessionId:'keep-me',projectId:'project-1',cwd});
 await assert.rejects(client.call('session.delete',{...params,projectId:'wrong'}),{code:'SESSION_CONFLICT'});
 assert.equal(fs.existsSync(dir),true);await assert.rejects(client.call('session.delete',{...params,sessionId:'../project'}),{code:'INVALID_ARGUMENT'});
 assert.deepEqual(await client.call('session.delete',params),{sessionId:params.sessionId,deleted:true});
 assert.equal(fs.existsSync(dir),false);assert.equal(fs.readFileSync(path.join(cwd,'code.ts'),'utf8'),'keep');
 assert.deepEqual((await client.call('session.list')).sessions.map(s=>s.sessionId),['keep-me']);
 assert.equal((await client.call('session.delete',params)).deleted,true);
 await assert.rejects(client.call('session.resume',params),{code:'SESSION_DELETED'});
 const {EventStore}=await import('../src/event-store.mjs');const reopened=new EventStore(path.join(root,'data'));
 assert.throws(()=>reopened.ensure(params),{code:'SESSION_DELETED'});assert.equal(reopened.list().length,1);
});
test('running, recovering and fork-mutating sessions refuse deletion',{timeout:10000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-delete-busy-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));let child;
 const daemon=await startDaemon({dataDir:root,runOptions:{sdkReady:()=>true,workerFactory:()=>{child=new Child();return child;}}});t.after(()=>daemon.close());
 const client=await connect(daemon.paths.socket);t.after(()=>client.socket.destroy());await client.call('hello',{protocolVersion:3,apiVersion:1});
 const params={sessionId:'busy',projectId:'p',cwd:root};await client.call('session.resume',params);
 for(const kind of ['mutating','recovering']){if(kind==='mutating')daemon.runs.mutating.add('busy');else daemon.runs.recovering.set('busy',{pid:process.pid,cwd:root,runId:'other'});await assert.rejects(client.call('session.delete',params),{code:'RUN_ACTIVE'});daemon.runs.mutating.clear();daemon.runs.recovering.clear();}
 await client.call('run.start',{sessionId:'busy',requestId:'run',prompt:'test',model:{provider:'deepseek',modelId:'deepseek-flash'},credential:{apiKey:'test'}});
 await assert.rejects(client.call('session.delete',params),{code:'RUN_ACTIVE'});child.emit('message',{type:'end'});child.emit('exit',0);
 assert.equal((await client.call('session.delete',params)).deleted,true);
});

 test('background naming never blocks the socket and explicit rename cancels its late result',{timeout:10000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-title-rpc-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));const children=[];
 const daemon=await startDaemon({dataDir:root,runOptions:{titleOptions:{workerFactory:()=>{const child=new Child();children.push(child);return child;}}}});t.after(()=>daemon.close());
 const client=await connect(daemon.paths.socket);t.after(()=>client.socket.destroy());const hello=await client.call('hello',{protocolVersion:3,apiVersion:1});assert.ok(hello.capabilities.includes('session.title'));
 await client.call('session.resume',{sessionId:'task-1',cwd:root,title:'原名称'});
 const pending=client.call('session.title.generate',{sessionId:'task-1',model:{provider:'deepseek',modelId:'deepseek-flash'},credential:{apiKey:'test-only'}});
 for(let i=0;!children.length&&i<100;i++)await new Promise(r=>setTimeout(r,5));assert.equal(children.length,1);
 await client.call('session.title.set',{sessionId:'task-1',title:'我的名称',titleRevision:1});assert.deepEqual(await pending,{title:null});
 assert.equal(daemon.store.snapshot('task-1').title,'我的名称');children[0].emit('message',{title:'迟到'});assert.equal(daemon.store.snapshot('task-1').title,'我的名称');
 });

test('command RPC prepares the configured proxy once, needs no Pi session and survives closing the phone bridge',{timeout:10000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-command-rpc-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const daemon=await startDaemon({dataDir:root});t.after(()=>daemon.close());
 const first=await connect(daemon.paths.socket);t.after(()=>first.socket.destroy());const hello=await first.call('hello',{protocolVersion:3,apiVersion:1});assert.ok(hello.capabilities.includes('jobs.command'));
 assert.equal((await first.call('directory.verify',{cwd:root})).cwd,fs.realpathSync(root));
 let preparations=0;const prepare=daemon.plugins.prepare.bind(daemon.plugins);daemon.plugins.prepare=async()=>{preparations++;return prepare();};
 const command={jobId:'job-rpc',sourceSessionId:'global-test',cwd:root,command:'sleep 0.2; printf offline-result'};
 await first.call('command.start',command);await first.call('command.start',command);assert.equal(preparations,1);first.socket.destroy();
 const second=await connect(daemon.paths.socket);t.after(()=>second.socket.destroy());await second.call('hello',{protocolVersion:3,apiVersion:1});let result;
 for(let n=0;n<100;n++){result=(await second.call('command.read',{jobId:'job-rpc'})).commandJob;if(result.status==='completed')break;await new Promise(resolve=>setTimeout(resolve,30));}
 assert.equal(result.status,'completed');assert.equal(result.output,'offline-result');assert.equal(daemon.store.list().length,0);assert.equal(daemon.runs.active.size,0);
});

test('stable and Dev daemons isolate identical session IDs, deletion, plugins and worker resource homes',{timeout:10000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-environments-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const daemons=[],clients=[],children=[];
 for(const environment of ['stable','dev']){
  const child=new Child();children.push(child);
  const daemon=await startDaemon({dataDir:path.join(root,environment),environment,runOptions:{sdkReady:()=>true,workerFactory:()=>child}});
  daemons.push(daemon);t.after(()=>daemon.close());
  const client=await connect(daemon.paths.socket);clients.push(client);t.after(()=>client.socket.destroy());
  assert.equal((await client.call('hello',{protocolVersion:3,apiVersion:1})).environment,environment);
  await client.call('session.resume',{sessionId:'same-id',projectId:'project',cwd:root,title:environment});
 }
 assert.notEqual(daemons[0].paths.socket,daemons[1].paths.socket);
 for(let i=0;i<2;i++){
  await clients[i].call('run.start',{sessionId:'same-id',requestId:'same-request',prompt:'inspect',model:{provider:'deepseek',modelId:'deepseek-flash'},credential:{apiKey:'test'}});
  assert.equal(children[i].sent[0].resourceHome,i===0?os.homedir():path.join(os.homedir(),'.agentgo-dev'));
  children[i].emit('message',{type:'end'});children[i].emit('exit',0);
 }
 assert.notEqual(daemons[0].store.directory('same-id'),daemons[1].store.directory('same-id'));
 const dev=clients[1],stable=clients[0];
 await dev.call('plugins.configure',{pluginId:'network-proxy',proxyRevision:0,config:{enabled:false,mode:'rule'}});
 assert.equal(fs.existsSync(path.join(root,'dev/plugins/network-proxy/settings.json')),true);
 assert.equal(fs.existsSync(path.join(root,'stable/plugins/network-proxy/settings.json')),false);
 await dev.call('session.delete',{sessionId:'same-id',projectId:'project',cwd:root});
 assert.equal((await dev.call('session.list')).sessions.length,0);
 assert.equal((await stable.call('session.list')).sessions[0].title,'stable');
});

test('two authenticated clients share model events and reject stale model writes before any worker starts',async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-shared-model-rpc-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 let workers=0;const daemon=await startDaemon({dataDir:root,runOptions:{sdkReady:()=>true,workerFactory:()=>{workers++;return new Child();}}});
 t.after(()=>daemon.close());const a=await connect(daemon.paths.socket),b=await connect(daemon.paths.socket);
 t.after(()=>{a.socket.destroy();b.socket.destroy();});
 for(const client of [a,b]){
  const hello=await client.call('hello',{protocolVersion:3,apiVersion:1});assert.ok(hello.capabilities.includes('session.model'));
  await client.call('session.resume',{sessionId:'chat',cwd:root});
 }
 const model={provider:'deepseek',modelId:'deepseek-flash',thinkingLevel:'low',fastMode:false};
 const saved=await a.call('session.model.set',{sessionId:'chat',modelRevision:0,model});
 assert.equal(saved.snapshot.modelRevision,1);
 const remote=await b.call('session.read',{sessionId:'chat'});
 assert.equal(remote.model.modelId,'deepseek-flash');assert.equal(remote.modelRevision,1);
 assert.ok(b.events.some(e=>e.type==='session.model'&&e.data.modelRevision===1));
 await assert.rejects(b.call('session.model.set',{sessionId:'chat',modelRevision:0,model:{...model,thinkingLevel:'high'}}),{code:'MODEL_CONFLICT'});
 assert.equal(workers,0);assert.equal((await a.call('session.read',{sessionId:'chat'})).model.thinkingLevel,'low');
});
