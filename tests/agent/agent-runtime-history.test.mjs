import assert from 'node:assert/strict';
import { test } from 'node:test';
import { task, host, target, AgentRemoteError, normalize, harness, visionAccount, visionAttachment, resourceFixture, navigationEntry } from '../helpers/agent-runtime-harness.mjs';

test('session resources uses the connected task protocol and returns independent display metadata without reading a key',async()=>{
  const resources=resourceFixture();const h=harness({capabilities:['sessions.resume','session.resources'],featureRequest:async method=>method==='session.resources'?{resources}:undefined});
  await h.runtime.connect(task,host);const result=await h.runtime.resources(task.id);
  assert.deepEqual(h.calls.filter(call=>call.method==='session.resources').map(call=>call.params),[{sessionId:task.id}]);
  assert.deepEqual(normalize(result),resources);assert.notStrictEqual(result,resources);assert.notStrictEqual(result[0],resources[0]);
  resources[0].description='changed after RPC';assert.equal(result[0].description,'Explain selected code');
  result[1].command='/changed-locally';assert.equal(resources[1].command,'/review');
  assert.equal(h.keyReads(),0);assert.equal(h.calls.some(call=>call.method==='run.start'||call.method==='run.enqueue'),false);
});

test('session resources accepts the remote protocol maximum resource name and an empty catalog',async()=>{
  const fullName='p'.repeat(250),name=fullName.slice(0,200),resources=[{id:'long-prompt',kind:'prompt',name,description:'',path:'/project/.pi/prompts/'+fullName+'.md',command:'/'+fullName}];
  const h=harness({capabilities:['sessions.resume','session.resources'],featureRequest:async method=>method==='session.resources'?{resources}:undefined});
  await h.runtime.connect(task,host);assert.deepEqual(normalize(await h.runtime.resources(task.id)),resources);
  resources.splice(0);assert.deepEqual(normalize(await h.runtime.resources(task.id)),[]);
});

test('session resources cannot dispatch against an unsupported or disconnected remote',async()=>{
  const unsupported=harness();await unsupported.runtime.connect(task,host);
  await assert.rejects(unsupported.runtime.resources(task.id),/暂不支持/);
  assert.equal(unsupported.calls.some(call=>call.method==='session.resources'),false);
  const disconnected=harness({capabilities:['sessions.resume','session.resources']});await disconnected.runtime.connect(task,host);disconnected.runtime.disconnect(task.id);
  await assert.rejects(disconnected.runtime.resources(task.id),/重连/);
  assert.equal(disconnected.calls.some(call=>call.method==='session.resources'),false);
});

test('malformed session resource catalogs cannot reach command insertion',async()=>{
  const skill=resourceFixture()[0];const badReplies=[{}, {resources:null}, {resources:{}}, {resources:[skill,skill]},
    ...[{kind:'extension'},{path:'relative/SKILL.md'},{path:'/project/line\nname.md'},
      {command:'/skill:explain-code\nrun'},{name:''},{name:'x'.repeat(201)},
      {description:'x'.repeat(2001)},{id:''}].map(patch=>({resources:[{...skill,...patch}]})),
    {resources:Array.from({length:257},(_,index)=>({...skill,id:'resource-'+index}))}];
  for(const reply of badReplies){
    const h=harness({capabilities:['sessions.resume','session.resources'],featureRequest:async method=>method==='session.resources'?reply:undefined});
    await h.runtime.connect(task,host);await assert.rejects(h.runtime.resources(task.id),/命令列表格式无效/);
    assert.equal(h.runtime.view(task.id).connected,true);assert.equal(h.keyReads(),0);
    assert.equal(h.calls.some(call=>call.method==='run.start'||call.method==='run.enqueue'),false);
  }
});
for(const change of ['disconnect','replace'])test('an asynchronous resource result from an old connection is rejected after '+change,async()=>{
  let release,requests=0;const resources=resourceFixture();
  const h=harness({capabilities:['sessions.resume','session.resources'],featureRequest:async method=>{
    if(method!=='session.resources')return undefined;
    if(++requests===1)return new Promise(resolve=>{release=()=>resolve({resources});});
    return {resources:[resources[1]]};
  }});
  await h.runtime.connect(task,host);const pending=h.runtime.resources(task.id);const rejected=assert.rejects(pending,/连接已改变/);
  assert.equal(typeof release,'function');
  if(change==='disconnect')h.runtime.disconnect(task.id);else await h.runtime.connect(task,{...host,hostname:'another-machine'});
  release();await rejected;
  assert.equal(h.runtime.view(task.id).connected,change==='replace');
  if(change==='replace')assert.deepEqual(normalize(await h.runtime.resources(task.id)),[resources[1]]);
  assert.equal(h.calls.some(call=>call.method==='run.start'||call.method==='run.enqueue'),false);
});

test('an image-only native draft starts one vision run and acknowledges the generated prompt',async()=>{
 const h=harness({savedAccounts:[visionAccount],capabilities:['sessions.resume','input.images']});
 await h.runtime.send({...task,draft:'',attachments:[visionAttachment()]},host);
 const requests=h.calls.filter(call=>call.method==='run.start');assert.equal(requests.length,1);
 assert.match(requests[0].params.prompt,/^Please review the images I attached/);
 assert.deepEqual(requests[0].params.images,[{path:visionAttachment().remotePath,mimeType:'image/png'}]);
 assert.ok(h.views.some(view=>view.acceptedPrompt===requests[0].params.prompt));assert.equal(h.records.get(task.id).pending,undefined);
});

test('global dispatch preserves target draft both after immediate acceptance and lost-response recovery',async()=>{
 const h=harness();await h.runtime.send(task,host,true);assert.ok(!h.views.some(v=>v.acceptedPrompt));
 const lost=harness({runError:new Error('network timeout')});await assert.rejects(lost.runtime.send(task,host,true),/timeout/);
 assert.equal(lost.records.get(task.id).pending.preserveDraft,true);
 const recovered=harness({lookupAccepted:true});recovered.records.set(task.id,lost.records.get(task.id));
 await recovered.runtime.connect(task,host);assert.equal(recovered.records.get(task.id).pending,undefined);assert.ok(!recovered.views.some(v=>v.acceptedPrompt));
 assert.ok(!recovered.calls.some(c=>c.method==='run.start'));
});

test('fork uses an off-page native anchor without changing the running source outbox or view',async()=>{
 const message={id:'user-live',piEntryId:'native-question',role:'user',text:'Question',runId:'past',createdAt:'now'};
 const branch={...task,id:'native-branch'};
 const h=harness({capabilities:['sessions.resume','session.fork'],
  snapshotPatch:{status:'running',activeRunId:'latest',messages:[message],history:{before:'native-question',total:12}},
  featureRequest:async(method,params,{snapshot})=>{
   if(method!=='session.fork')return undefined;
   assert.equal(params.messageId,'pi-off-page');assert.equal(h.records.get(branch.id).fork.messageId,'pi-off-page');
   return {snapshot:{...snapshot,status:'idle',activeRunId:null,sessionId:branch.id,messages:[],history:{total:0}},draft:'Earlier question'};
  }});
 await h.runtime.connect(task,host);
 h.records.get(task.id).control={kind:'queue',requestId:'pending'};
 const before=normalize(h.records.get(task.id)), viewBefore=normalize(h.runtime.view(task.id));
 const count=h.views.filter(view=>view.taskId===task.id).length;
 assert.equal(await h.runtime.fork(task,host,'pi-off-page',branch),'Earlier question');
 assert.deepEqual(normalize(h.runtime.view(task.id)),viewBefore);
 assert.deepEqual(normalize(h.records.get(task.id)),before);
 assert.equal(h.views.filter(view=>view.taskId===task.id).length,count);
 assert.equal(h.records.get(branch.id).fork,undefined);
});

test('accumulated history survives checkpoints, resynchronization and overlapping reconnect snapshots',async()=>{
 const message=id=>({id:'pi-'+id,piEntryId:id,role:'user',text:id,runId:id,createdAt:'now'});
 const h=harness({snapshotPatch:{messages:[message('recent')],history:{before:'recent',total:100}},
  featureRequest:async(method,params,{snapshot})=>method==='session.history'?{snapshot:{...snapshot,messages:[message('older')],
   history:{before:'older',after:'older',total:100}}}:undefined});
 await h.runtime.connect(task,host);await h.runtime.loadHistory(task.id,'before');
 assert.equal(h.runtime.view(task.id).snapshot.messages.length,2);
 h.emit({sessionId:task.id,runId:null,seq:1,time:'later',type:'session.history',data:{messages:[message('recent')],history:{before:'recent',total:100}}});
 assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages).map(m=>m.text),['older','recent']);
 h.patchSnapshot({latestSeq:3});h.emit({sessionId:task.id,runId:null,seq:3,time:'later',type:'session.title',data:{title:'New title',titleRevision:1}});
 await new Promise(setImmediate);
 assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages).map(m=>m.text),['older','recent']);
 assert.equal(h.runtime.view(task.id).snapshot.history.before,'older');
 h.runtime.disconnect(task.id);await h.runtime.connect(task,host);
 assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages).map(m=>m.text),['older','recent']);
 assert.equal(h.runtime.view(task.id).snapshot.history.before,'older');
});

test('paging rejects concurrent requests and invalid responses, and fences late replies after disconnect',async()=>{
 let release;const original={id:'pi-current',piEntryId:'current',role:'user',text:'Keep',runId:'old',createdAt:'now'};
 const h=harness({snapshotPatch:{messages:[original],history:{before:'current',total:100}},
  featureRequest:async method=>method==='session.history'?new Promise(resolve=>{release=resolve;}):undefined});
 await h.runtime.connect(task,host);const first=h.runtime.loadHistory(task.id,'before');await new Promise(setImmediate);
 await assert.rejects(h.runtime.loadHistory(task.id,'before'),/同步/);
 release({snapshot:{...h.runtime.view(task.id).snapshot,messages:[{}]}});await assert.rejects(first,/历史页面无效/);
 assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages),[original]);
 const second=h.runtime.loadHistory(task.id,'before');await new Promise(setImmediate);h.runtime.disconnect(task.id);
 release({snapshot:{...h.runtime.view(task.id).snapshot,messages:[]}});await assert.rejects(second,/连接已变化/);
 assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages),[original]);assert.equal(h.runtime.view(task.id).connected,false);
});

test('directory pagination restarts a changed revision and never publishes or persists mixed excerpts',async()=>{
 let attempt=0;
 const h=harness({featureRequest:async(method,params)=>{
  if(method!=='session.navigation')return;
  if(params.offset===0){attempt++;return {navigation:{revision:'r'+attempt,total:3,anchors:[navigationEntry(attempt===1?99:0)],nextOffset:1,hasMore:true}};}
  if(attempt===1)throw new AgentRemoteError('HISTORY_CHANGED','History changed');
  assert.equal(params.revision,'r2');return {navigation:{revision:'r2',total:3,anchors:[navigationEntry(1),navigationEntry(2)],nextOffset:3,hasMore:false}};
 }});
 await h.runtime.connect(task,host);const before=h.runtime.view(task.id).snapshot;
 const result=await h.runtime.readNavigation(task.id);
 assert.equal(attempt,2);assert.equal(result.revision,'r2');assert.deepEqual(normalize(result.anchors).map(entry=>entry.piEntryId),['entry-0','entry-1','entry-2']);
 assert.equal(h.runtime.view(task.id).snapshot,before);assert.equal(JSON.stringify([...h.records.values()]).includes('Question'),false);
});

test('malformed, duplicate and non-progressing directories stop instead of looping or showing partial totals',async()=>{
 for(const patch of [{nextOffset:0},{total:0},{anchors:[]},{anchors:[navigationEntry(0),navigationEntry(0)],nextOffset:2,total:3},
  {anchors:[{...navigationEntry(0),text:'x'.repeat(513)}]}]){
  const h=harness({featureRequest:async method=>method==='session.navigation'?{navigation:{revision:'r',total:2,anchors:[navigationEntry(0)],nextOffset:1,hasMore:true,...patch}}:undefined});
  await h.runtime.connect(task,host);await assert.rejects(h.runtime.readNavigation(task.id),/目录/);
  assert.equal(h.calls.filter(call=>call.method==='session.navigation').length,1);
 }
});

test('late directory replies are fenced after connection replacement',async()=>{
 let release;const h=harness({featureRequest:async method=>method==='session.navigation'?new Promise(resolve=>{release=resolve;}):undefined});
 await h.runtime.connect(task,host);const pending=h.runtime.readNavigation(task.id);await new Promise(setImmediate);
 h.runtime.disconnect(task.id);release({navigation:{revision:'r',total:0,anchors:[],nextOffset:0,hasMore:false}});
 await assert.rejects(pending,/连接已变化/);
});

test('around history requests replace disjoint bodies, preserve aliases and never start a run',async()=>{
 const current={id:'transport-current',piEntryId:'current',role:'user',text:'Current',runId:'r',createdAt:'now'};
 const target={id:'pi-target',piEntryId:'target',role:'user',text:'Target',runId:'r',createdAt:'now'};
 const h=harness({snapshotPatch:{messages:[current],history:{before:'current',total:200}},featureRequest:async(method,params,{snapshot})=>{
  if(method!=='session.history')return;assert.equal(params.around,'target');assert.equal(params.before,undefined);assert.equal(params.after,undefined);
  return {snapshot:{...snapshot,messages:[target],history:{before:'target',after:'target',total:200,revision:'r'}}};
 }});
 await h.runtime.connect(task,host);await h.runtime.loadHistory(task.id,'around','target');
 assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages),[target]);assert.equal(h.calls.some(call=>call.method==='run.start'),false);
 await assert.rejects(h.runtime.loadHistory(task.id,'around','bad target'),/位置无效/);
});

test('history page response and live events in the same chunk retain the tail and prepend older messages',async()=>{
 let release;const h=harness({snapshotPatch:{history:{before:'new',total:100},
  messages:[{id:'pi-new',piEntryId:'new',role:'user',text:'Current question',runId:'current',createdAt:'now'}]},featureRequest:async method=>{
  if(method==='session.history')return new Promise(resolve=>{release=resolve;});
 }});
 await h.runtime.connect(task,host);const paging=h.runtime.loadHistory(task.id,'before');await new Promise(resolve=>setTimeout(resolve,0));
 h.emit({sessionId:task.id,runId:'r',seq:1,type:'run.started',time:'now',data:{prompt:'New work',requestId:'req'}});
 release({snapshot:{...h.runtime.view(task.id).snapshot,history:{after:'old',total:100},messages:[{id:'pi-old',piEntryId:'old',role:'user',text:'Old question',runId:'old',createdAt:'now'}]}});
 await paging;const view=h.runtime.view(task.id);assert.equal(view.snapshot.status,'running');assert.equal(view.snapshot.latestSeq,1);
 assert.deepEqual(normalize(view.snapshot.messages).map(message=>message.text),['Old question','Current question','New work']);
 assert.equal(view.snapshot.history.after,undefined);assert.equal(view.snapshot.history.before,undefined);
 assert.equal(h.keyReads(),0);assert.equal(h.calls.some(call=>call.method==='run.start'),false);
});

test('failed paging drains buffered events and stale detail responses cannot update a disconnected conversation',async()=>{
 let rejectPage,resolveDetail;const h=harness({snapshotPatch:{history:{before:'new',total:100}},featureRequest:async method=>{
  if(method==='session.history')return new Promise((_resolve,reject)=>{rejectPage=reject;});
  if(method==='session.detail')return new Promise(resolve=>{resolveDetail=resolve;});
 }});
 await h.runtime.connect(task,host);const paging=h.runtime.loadHistory(task.id,'before');await new Promise(resolve=>setTimeout(resolve,0));
 h.emit({sessionId:task.id,runId:'r',seq:1,type:'run.started',time:'now',data:{prompt:'New work',requestId:'req'}});
 rejectPage(new Error('Read failed'));await assert.rejects(paging,/Read failed/);assert.equal(h.runtime.view(task.id).snapshot.messages[0].text,'New work');
 const reading=h.runtime.readDetail(task.id,'entry:0','output',0);await new Promise(resolve=>setTimeout(resolve,0));
 h.runtime.disconnect(task.id);resolveDetail({detail:{detailRef:'entry:0',field:'output',text:'late',nextOffset:4,hasMore:false}});
 await assert.rejects(reading,/连接已变化/);
});

test('detail cursor must advance by the returned text length',async()=>{
 const h=harness({featureRequest:async method=>method==='session.detail'?{detail:{detailRef:'entry:0',field:'output',text:'',nextOffset:0,hasMore:true}}:undefined});
 await h.runtime.connect(task,host);await assert.rejects(h.runtime.readDetail(task.id,'entry:0','output',0),/内容响应无效/);
});

test('turn file pagination pins the first user entry and does not alter the transcript', async () => {
 const files = Array.from({length:405}, (_, i) => ({path:'file-' + i, previousPath:'', status:'M', added:1, removed:1, binary:false}));
 const h = harness({featureRequest:async (method, params) => {
  if (method !== 'session.changes') return;
  if (params.offset) assert.equal(params.turnId, 'selected-turn');
  const page = files.slice(params.offset, params.offset + params.limit), nextOffset = params.offset + page.length;
  return {changes:{turnId:'selected-turn', root:'/project', state:'completed', fileCount:files.length, files:page, nextOffset, hasMore:nextOffset < files.length}};
 }});
 await h.runtime.connect(task, host); const before = h.runtime.view(task.id).snapshot;
 const result = await h.runtime.readChanges(task.id);
 assert.deepEqual(normalize(result.files), files); assert.equal(result.turnId, 'selected-turn');
 assert.equal(h.calls.filter(call => call.method === 'session.changes').length, 2);
 assert.equal(h.runtime.view(task.id).snapshot, before); assert.equal(h.keyReads(), 0);
});

test('turn file replies stop on non-progressing pages and discarded connections', async () => {
 const change = {turnId:'turn', root:'/project', state:'completed', fileCount:5, files:[], nextOffset:0, hasMore:true};
 const h = harness({featureRequest:async method => method === 'session.changes' ? {changes:change} : undefined});
 await h.runtime.connect(task, host); await assert.rejects(h.runtime.readChanges(task.id), /分页无效/);
 let release;
 const other = harness({featureRequest:async method => method === 'session.changes' ? new Promise(resolve => {release = resolve;}) : undefined});
 await other.runtime.connect(task, host); const pending = other.runtime.readChanges(task.id); await new Promise(setImmediate);
 other.runtime.disconnect(task.id); release({changes:{...change, fileCount:0, hasMore:false}});
 await assert.rejects(pending, /连接已变化/);
});

test('desktop refresh reads one authoritative snapshot without creating connections or replaying queued operations', async () => {
  const h = harness();
  assert.equal(await h.runtime.refreshStatus('unknown-task'), false); assert.equal(h.calls.length, 0);
  await h.runtime.connect(task, host);
  const before = h.calls.length, reads = h.keyReads();
  const record = h.records.get(task.id);
  h.records.set(task.id, { ...record, pending: { requestId: 'do-not-resend', prompt: 'Pending user message' } });
  h.patchSnapshot({ status: 'running', activeRunId: 'new-run', latestSeq: 4 });
  assert.equal(await h.runtime.refreshStatus(task.id), true);
  assert.deepEqual(h.calls.slice(before).map(call => call.method), ['session.subscribe']);
  assert.equal(h.calls.at(-1).timeout, 8000); assert.equal(h.keyReads(), reads);
  assert.equal(h.runtime.view(task.id).snapshot.activeRunId, 'new-run');
  assert.equal(h.records.get(task.id).pending.requestId, 'do-not-resend');
  h.runtime.disconnect(task.id);
  const count = h.calls.length; assert.equal(await h.runtime.refreshStatus(task.id), false); assert.equal(h.calls.length, count);
});

test('desktop refresh cannot install a late response after a disconnect and reports request failures', async () => {
  let release, fail = false;
  const h = harness({ featureRequest: async method => {
    if (method !== 'session.subscribe') return;
    if (fail) throw Error('network unavailable');
    return new Promise(resolve => { release = resolve; });
  } });
  await h.runtime.connect(task, host);
  const before = h.runtime.view(task.id).snapshot;
  const pending = h.runtime.refreshStatus(task.id); await new Promise(setImmediate);
  h.runtime.disconnect(task.id);
  release({ snapshot: { ...before, status: 'running', activeRunId: 'stale-run', latestSeq: 4 } });
  assert.equal(await pending, false); assert.notEqual(h.runtime.view(task.id).snapshot.activeRunId, 'stale-run');
  await h.runtime.connect(task, host); fail = true;
  assert.equal(await h.runtime.refreshStatus(task.id), false);
});
