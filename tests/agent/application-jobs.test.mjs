import test from 'node:test';
import assert from 'node:assert/strict';
import {loadEts} from '../helpers/ets-loader.mjs';
const models=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const management=loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets',{'./WorkbenchModels':models});
const onboarding=loadEts('entry/src/main/ets/core/workspace/Onboarding.ets',{'./WorkbenchModels':models});
const terminalHandoff=loadEts('entry/src/main/ets/core/workspace/TerminalHandoff.ets',{'./WorkbenchModels':models});
const {ApplicationManagement}=loadEts('entry/src/main/ets/core/application/ApplicationManagement.ets',{'../workspace/WorkbenchModels':models,'../workspace/WorkbenchManagement':management,'../workspace/Onboarding':onboarding,'../workspace/TerminalHandoff':terminalHandoff});
const jobModels=loadEts('entry/src/main/ets/core/application/ApplicationJobModels.ets');
const plain=value=>JSON.parse(JSON.stringify(value));
const tick=()=>new Promise(resolve=>setTimeout(resolve,0));
class RemoteError extends Error{constructor(code,message){super(message);this.code=code;}}
function setup(saved=[]) {
 let serial=0,state={...models.emptyWorkbench(),hosts:[{id:'h',name:'mac',hostname:'example',port:22,username:'dev',credentialId:'secret'}]};
 const records=new Map(saved.map(job=>[job.id,plain(job)])),calls=[],delegated=[];let hello,remoteRead,delegateError,delegateWait,sessionBeforeCreate,creationError; const created=[];
 const remote={request:async(host,method,params)=>{
   calls.push({host:host.id,method,params:plain(params)});
   if(method==='hello'){if(hello)await hello;return {};}
   if(method==='directory.verify'){if(params.cwd==='/missing')throw new RemoteError('DIRECTORY_NOT_FOUND','不存在');return {cwd:params.cwd.replace('/alias','/real')};}
   if(method==='command.start')return {commandJob:{status:'running',error:'',output:'',nextOffset:0,hasMore:false,updatedAt:'now'}};
   if(method==='command.read'||method==='run.read'){
     if(remoteRead)return remoteRead(method,params);
     const result={status:'completed',runId:'run-original',output:'done'.slice(params.offset??0,(params.offset??0)+(params.limit??8000)),nextOffset:Math.min(4,(params.offset??0)+(params.limit??8000)),hasMore:(params.offset??0)+(params.limit??8000)<4,exitCode:0,error:'',updatedAt:'now'};
     return method==='command.read'?{commandJob:result}:{delegatedRun:result};
   }
   if(method==='command.cancel')return {commandJob:{status:'cancel_requested',error:'',output:'',nextOffset:0,hasMore:false,updatedAt:'now'}};
   if(method==='run.lookup')return {accepted:true,runId:'run-original'};
   if(method==='run.stop')return {requested:true};
   throw Error(method);
 }};
 const agent={sync:async()=>{},delegate:async(task,host,requestId,onSubmit)=>{if(delegateWait)await delegateWait;if(delegateError)throw delegateError;onSubmit();delegated.push({task:plain(task),requestId});return 'run-original';}};
 const {ApplicationJobService}=loadEts('entry/src/main/ets/core/application/ApplicationJobService.ets',{
 '@kit.ArkTS':{util:{generateRandomUUID:()=>String(++serial)}},'../agent/AgentRpcClient':{AgentRemoteError:RemoteError},'../workspace/WorkbenchModels':models,
 '../workspace/WorkbenchManagement':management,'../workspace/SessionDeletion':{sessionDeletionPending:()=>false},
 '../workspace/AgentConversationProjection':{projectAgentConversation:(task,snapshot)=>({...task,messages:snapshot.messages})},'./ApplicationJobModels':jobModels
 },{setTimeout:(fn,ms)=>{const t=setTimeout(fn,ms);if(ms>=3000)t.unref();return t;},clearTimeout});
 const storage={load:()=>Array.from(records.values()).map(plain),save:job=>records.set(job.id,plain(job))};
 const persistence={snapshot:()=>plain(state),commit:async(_base,next)=>{state=plain(next);}};
 const domain=new ApplicationManagement({...persistence,ready:()=>true,deleteSessions:async()=>{throw Error('not used');}});
 const context={...persistence,saveProject:project=>domain.saveProject(project),createSession:async(projectId,title,id)=>{created.push({projectId,title,id});if(sessionBeforeCreate)await sessionBeforeCreate;if(creationError)throw creationError;return domain.createSession(projectId,title,false,'',id);}};
 const service=new ApplicationJobService(context,storage,remote,agent);
 return {service,calls,delegated,records,created,beforeCreate:value=>{sessionBeforeCreate=value;},rejectCreation:error=>{creationError=error;},setMembershipPolicy:policy=>{context.requireMembership=policy;},state:()=>state,replace:value=>{state=plain(value);},pause:value=>{hello=value;},read:value=>{remoteRead=value;},rejectDelegate:error=>{delegateError=error;},beforeSubmit:value=>{delegateWait=value;},restart:()=>new ApplicationJobService(context,storage,remote,agent)};
}
async function start(h,name,args,operation='operation-1'){const result=JSON.parse(await h.service.execute(name,args,'global-source',operation));await tick();await tick();return result.jobId;}
test('command acceptance is durable and duplicate receipt returns the same job without replay',async()=>{
 const h=setup(),id=await start(h,'remote_exec',{hostId:'h',command:'pwd'});
 assert.equal(h.records.get(id).sent,true);const duplicate=JSON.parse(await h.service.execute('remote_exec',{hostId:'h',command:'pwd'},'global-source','operation-1'));
 assert.equal(duplicate.jobId,id);assert.equal(h.calls.filter(c=>c.method==='command.start').length,1);
 const reopened=h.restart();const output=JSON.parse(await reopened.execute('read_job',{jobId:id},'other','read'));
 assert.equal(output.status,'completed');assert.equal(output.output,'done');assert.equal(output.exitCode,0);assert.equal(h.calls.filter(c=>c.method==='command.start').length,1);
});
test('new delegation verifies the directory, reuses projects and preserves selection and existing drafts',async()=>{
 const h=setup();const source=models.newGlobalTask();source.draft='phone draft';h.replace({...h.state(),tasks:[source],selectedTaskId:source.id});
 const first=await start(h,'delegate_session',{hostId:'h',directory:'/alias/project',prompt:'inspect'});
 assert.equal(h.state().projects[0].locations[0].directory,'/real/project');assert.equal(h.state().tasks.length,2);assert.equal(h.state().selectedTaskId,source.id);assert.equal(h.state().tasks.find(t=>t.id===source.id).draft,'phone draft');
 assert.equal(h.delegated[0].task.draft,'inspect');assert.equal(h.delegated[0].requestId,first);assert.equal(h.state().tasks[0].draft,'');
 await start(h,'delegate_session',{hostId:'h',directory:'/real/project',prompt:'second'},'operation-2');assert.equal(h.state().projects.length,1);assert.equal(h.state().tasks.length,3);
 const target=h.state().tasks[0];target.draft='remote draft';target.attachments=[{id:'file'}];
 const third=await start(h,'delegate_session',{sessionId:target.id,prompt:'follow up'},'operation-3');assert.ok(third);assert.equal(h.state().tasks[0].draft,'remote draft');assert.equal(h.state().tasks[0].attachments.length,1);
});
test('missing directory and global or ambiguous target cannot create or delegate a session',async()=>{
 const h=setup();const id=await start(h,'delegate_session',{hostId:'h',directory:'/missing',prompt:'inspect'});assert.equal(h.records.get(id).status,'failed');assert.equal(h.state().tasks.length,0);assert.equal(h.delegated.length,0);
 const source=models.newGlobalTask();h.replace({...h.state(),tasks:[source]});await assert.rejects(h.service.execute('delegate_session',{sessionId:source.id,prompt:'recurse'},source.id,'new'),/远程项目/);
 await assert.rejects(h.service.execute('delegate_session',{sessionId:source.id,hostId:'h',prompt:'mixed'},source.id,'new'),/只传/);
});
test('cancelling during connection setup prevents any command from being submitted',async()=>{
 const h=setup();let release;h.pause(new Promise(resolve=>release=resolve));
 const id=JSON.parse(await h.service.execute('remote_exec',{hostId:'h',command:'side-effect'},'global-source','one')).jobId;
 await h.service.execute('cancel_job',{jobId:id},'global-source','cancel');release();await tick();await tick();
 assert.equal(h.calls.some(c=>c.method==='command.start'),false);assert.equal(h.records.get(id).status,'cancelled');
});
test('unknown delivery survives restart and cancellation never targets a newer run in the same session',async()=>{
 const h=setup();const id=await start(h,'delegate_session',{hostId:'h',directory:'/project',prompt:'inspect'});
 const reopened=h.restart();h.read(async()=>{throw Error('disconnected');});const unknown=JSON.parse(await reopened.execute('read_job',{jobId:id},'source','read'));assert.equal(unknown.status,'unknown');assert.equal(h.delegated.length,1);
 await reopened.execute('cancel_job',{jobId:id},'source','cancel');assert.equal(h.calls.find(c=>c.method==='run.stop').params.runId,'run-original');assert.equal(h.records.get(id).status,'cancel_requested');
});
test('busy existing session rejects without overwriting its draft or starting another run',async()=>{
 const h=setup();await start(h,'delegate_session',{hostId:'h',directory:'/project',prompt:'first'});const task=h.state().tasks[0];task.draft='unsent';h.rejectDelegate(new RemoteError('RUN_ACTIVE','busy'));
 const id=await start(h,'delegate_session',{sessionId:task.id,prompt:'second'},'second');assert.equal(h.records.get(id).status,'failed');assert.equal(h.records.get(id).sent,false);assert.equal(h.delegated.length,1);assert.equal(h.state().tasks[0].draft,'unsent');
});
test('wait returns as soon as a job finishes and never emits long output',async()=>{
 const h=setup();const id=await start(h,'remote_exec',{hostId:'h',command:'pwd'});const started=Date.now();const result=JSON.parse(await h.service.execute('wait_jobs',{jobIds:[id],timeoutSeconds:1},'s','wait'));
 assert.ok(Date.now()-started<1000);assert.equal(result[0].status,'completed');assert.equal(result[0].output,undefined);
});
test('host retargeting cannot query or cancel an old job on another machine',async()=>{
 const h=setup();const id=await start(h,'remote_exec',{hostId:'h',command:'pwd'});const state=h.state();state.hosts[0].hostname='different';h.replace(state);
 const result=JSON.parse(await h.service.execute('read_job',{jobId:id},'s','read'));assert.equal(result.status,'unknown');assert.match(result.error,/地址已改变/);assert.equal(h.calls.some(c=>c.method==='command.read'),false);
});

test('invalid or blank task input never starts a connection or creates a project',async()=>{
 const h=setup();for(const [name,args] of [['remote_exec',{hostId:'h',command:'  '}],['delegate_session',{hostId:'h',directory:'/project',prompt:'  '}],['delegate_session',{hostId:'h',directory:'relative',prompt:'task'}]])await assert.rejects(h.service.execute(name,args,'s','invalid'),/不能为空|绝对/);
 assert.equal(h.calls.length,0);assert.equal(h.records.size,0);assert.equal(h.state().projects.length,0);
});

test('send_message immediately returns a durable receipt while remote setup is still pending',async()=>{const h=setup();await start(h,'delegate_session',{hostId:'h',directory:'/project',prompt:'first'});const target=h.state().tasks[0];let release;h.pause(new Promise(r=>release=r));const began=Date.now();const response=JSON.parse(await h.service.execute('send_message',{sessionId:target.id,prompt:'later'},'source','send-once'));assert.ok(Date.now()-began<500);assert.equal(response.received,true);assert.equal(response.accepted,false);assert.equal(h.records.get(response.jobId).args.prompt,'later');const duplicate=JSON.parse(await h.service.execute('send_message',{sessionId:target.id,prompt:'later'},'source','send-once'));assert.equal(duplicate.jobId,response.jobId);release();await tick();await tick();assert.equal(h.records.get(response.jobId).accepted,true);h.service.dispose();});
test('busy target queues a message and resumes in order without touching its draft',async()=>{const h=setup();await start(h,'delegate_session',{hostId:'h',directory:'/project',prompt:'first'});const target=h.state().tasks[0];target.draft='keep';h.rejectDelegate(new RemoteError('RUN_ACTIVE','busy'));const id=await start(h,'send_message',{sessionId:target.id,prompt:'queued'},'queued');assert.equal(h.records.get(id).status,'queued');assert.equal(h.records.get(id).sent,false);const next=await start(h,'send_message',{sessionId:target.id,prompt:'next'},'next');assert.equal(h.records.get(next).status,'queued');h.rejectDelegate(undefined);h.service.setActive(true);await tick();await tick();assert.equal(h.records.get(id).status,'running');assert.equal(h.delegated.at(-1).task.draft,'queued');assert.equal(h.state().tasks[0].draft,'keep');h.service.dispose();});
test('queued messages survive restart and cancellation prevents later delivery',async()=>{const h=setup();await start(h,'delegate_session',{hostId:'h',directory:'/project',prompt:'first'});const target=h.state().tasks[0];h.service.setActive(false);const id=await start(h,'send_message',{sessionId:target.id,prompt:'persist'},'saved');assert.equal(h.records.get(id).status,'queued');h.service.dispose();const restored=h.restart();restored.setActive(true);await tick();await tick();assert.equal(h.records.get(id).accepted,true);assert.equal(h.delegated.filter(x=>x.requestId===id).length,1);restored.dispose();});

test('cancel after target connection but before run submission cannot deliver a queued message',async()=>{const h=setup();await start(h,'delegate_session',{hostId:'h',directory:'/project',prompt:'first'});const target=h.state().tasks[0];let release;h.beforeSubmit(new Promise(r=>release=r));const id=await start(h,'send_message',{sessionId:target.id,prompt:'never-send'},'cancel-late');await h.service.execute('cancel_job',{jobId:id},'source','cancel');release();await tick();await tick();assert.equal(h.records.get(id).status,'cancelled');assert.equal(h.records.get(id).sent,false);assert.equal(h.delegated.length,1);h.service.dispose();});

test('membership denies new jobs but preserves idempotent replies and reads for accepted jobs',async()=>{
 const h=setup();const id=await start(h,'remote_exec',{hostId:'h',command:'pwd'});
 h.setMembershipPolicy(()=>{throw Error('会员已到期');});
 await assert.rejects(h.service.execute('remote_exec',{hostId:'h',command:'pwd'},'global-source','new-operation'),/会员已到期/);
 const repeated=JSON.parse(await h.service.execute('remote_exec',{hostId:'h',command:'pwd'},'global-source','operation-1'));
 assert.equal(repeated.jobId,id);assert.equal(h.records.size,1);
 const output=JSON.parse(await h.service.execute('read_job',{jobId:id},'global-source','read'));assert.equal(output.status,'completed');h.service.dispose();
});


test('delegated creation uses the same project and session title validation as UI commands', async () => {
 const h=setup();
 await assert.rejects(h.service.verifyProject('h','/project','two\nlines'),/项目名称/);
 assert.equal(h.state().projects.length,0);
 await assert.rejects(h.service.verifyProject('h','/project','x'.repeat(81)),/项目名称/);
 assert.equal(h.state().projects.length,0);
 const result=JSON.parse(await h.service.verifyProject('h','/project','  Shared project  '));
 assert.equal(h.state().projects[0].name,'Shared project');
 const id=await start(h,'delegate_session',{projectId:result.projectId,title:'bad\nname',prompt:'inspect'},'bad-title');
 assert.equal(h.records.get(id).status,'failed');assert.match(h.records.get(id).error,/会话名称/);
 assert.equal(h.state().tasks.length,0);assert.equal(h.delegated.length,0);
 const good=await start(h,'delegate_session',{projectId:result.projectId,title:'  Valid name  ',prompt:'inspect'},'good-title');
 assert.equal(h.records.get(good).status,'running');assert.equal(h.state().tasks[0].title,'Valid name');
 assert.equal(h.created.at(-1).id,h.records.get(good).sessionId);h.service.dispose();
});

test('delegated target reservation survives interruption before state commit and resumes the same session ID', async () => {
 const h=setup();let release;h.beforeCreate(new Promise(resolve=>release=resolve));
 const id=await start(h,'delegate_session',{hostId:'h',directory:'/project',title:'Stable target',prompt:'inspect'},'stable-creation');
 const checkpoint=plain(h.records.get(id)),reserved=checkpoint.sessionId;assert.ok(reserved);assert.equal(h.state().tasks.length,0);
 assert.equal(h.created[0].id,reserved);assert.equal(h.delegated.length,0);
 // Simulate the precommit worker dying after its job record was durable.
 h.rejectCreation(Error('process interrupted'));h.service.dispose();release();await tick();await tick();
 assert.equal(h.state().tasks.length,0);assert.equal(h.records.get(id).sent,false);
 h.records.set(id,checkpoint);
 h.beforeCreate(undefined);h.rejectCreation(undefined);
 const restored=h.restart();restored.setActive(true);await tick();await tick();
 assert.equal(h.records.get(id).sessionId,reserved);assert.equal(h.state().tasks.length,1);assert.equal(h.state().tasks[0].id,reserved);
 assert.deepEqual(h.created.map(item=>item.id),[reserved,reserved]);assert.equal(h.delegated.length,1);
 restored.dispose();
});

test('cancel while the shared creation is pending never sends its prepared target', async () => {
 const h=setup();let release;h.beforeCreate(new Promise(resolve=>release=resolve));
 const id=await start(h,'delegate_session',{hostId:'h',directory:'/project',prompt:'never send'},'cancel-creation');
 const reserved=h.records.get(id).sessionId;assert.ok(reserved);
 await h.service.execute('cancel_job',{jobId:id},'source','cancel');release();await tick();await tick();
 assert.equal(h.records.get(id).status,'cancelled');assert.equal(h.records.get(id).sent,false);
 assert.equal(h.state().tasks[0].id,reserved);assert.equal(h.delegated.length,0);h.service.dispose();
});
