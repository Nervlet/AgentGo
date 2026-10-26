import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import {EventStore} from '../src/event-store.mjs';
import { controlText } from './helpers/control.mjs';
import {WorktreeService} from '../src/worktree-service.mjs';
import {RunService} from '../src/run-service.mjs';
import {git,gitIdentity} from '../src/workspace-git.mjs';

test('real Pi worker declares completion, repairs failed verification through IPC, and survives acceptance retry', {timeout:60000}, async t=>{
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-worktree-sdk-'));
  const source=path.join(root,'project');fs.mkdirSync(source);
  await git(source,['init','-b','main']);fs.writeFileSync(path.join(source,'initial.txt'),'initial');
  await git(source,['add','.']);await git(source,['commit','-m','Initial'],{env:gitIdentity});
  const store=new EventStore(path.join(root,'data'));
  const worktrees=new WorktreeService(store,{waitMs:10,waitLimitMs:30000});
  store.ensure({sessionId:'task',cwd:source,projectId:'p'});
  await worktrees.configure({sessionId:'task',workspaceMode:'worktree'});
  let requests=0,toolAdvertised=false,sawRepair=false;
  const completion={status:'complete',summary:'Create verified file',verificationCommand:'test "$(cat result.txt)" = good'};
  const server=http.createServer(async(req,res)=>{
    const chunks=[];for await(const chunk of req)chunks.push(chunk);
    const body=JSON.parse(Buffer.concat(chunks));requests++;
    toolAdvertised ||= body.tools?.some(tool=>tool.function?.name==='agentgo_finish_task');
    sawRepair ||= JSON.stringify(body.messages).includes('The integration verification failed');
    res.writeHead(200,{'content-type':'text/event-stream'});
    const chunk=(delta,finish_reason=null)=>res.write('data: '+JSON.stringify({id:'fixture',object:'chat.completion.chunk',created:1,model:'deepseek-flash',choices:[{index:0,delta,finish_reason}]})+'\n\n');
    chunk({role:'assistant'});
    if([1,4].includes(requests)){
      chunk({tool_calls:[{index:0,id:'write-'+requests,type:'function',function:{name:'write',arguments:JSON.stringify({path:'result.txt',content:requests===1?'bad':'good'})}}]});chunk({},'tool_calls');
    } else if([2,5].includes(requests)){
      chunk({tool_calls:[{index:0,id:'finish-'+requests,type:'function',function:{name:'agentgo_finish_task',arguments:JSON.stringify(completion)}}]});chunk({},'tool_calls');
    } else {chunk({content:'Task complete; integration status is managed by the application.'});chunk({},'stop');}
    res.end('data: [DONE]\n\n');
  });
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const runs=new RunService(store,{worktrees,resourceHome:root});
  t.after(async()=>{await runs.shutdown();server.closeAllConnections();await new Promise(resolve=>server.close(resolve));fs.rmSync(root,{recursive:true,force:true});});
  const params={sessionId:'task',requestId:'once',prompt:'Create the fixture',model:{provider:'deepseek',modelId:'deepseek-flash',baseUrl:'http://127.0.0.1:'+server.address().port+'/v1'},credential:{apiKey:'synthetic-worktree-fixture-key'}};
  const accepted=runs.start(params);
  assert.equal(runs.start(params).runId,accepted.runId);
  const deadline=Date.now()+45000;
  while(runs.active.size&&Date.now()<deadline)await new Promise(resolve=>setTimeout(resolve,20));
  assert.equal(runs.active.size,0);
  const final=store.snapshot('task');
  assert.equal(final.status,'idle',JSON.stringify(final.lastError));
  assert.equal(final.workspace.state,'merged',JSON.stringify(final.workspace));
  assert.ok(toolAdvertised);assert.ok(sawRepair);assert.equal(requests,6);
  assert.equal(fs.readFileSync(path.join(source,'result.txt'),'utf8'),'good');
  assert.equal((await git(source,['rev-list','--count','HEAD'])).trim(),'2');
  assert.equal(runs.start(params).duplicate,true);
  assert.equal(controlText(store.control.dataDir).includes(params.credential.apiKey),false);
  const firstFile=store.record('task').history.file;
  const off=await worktrees.configure({sessionId:'task',workspaceMode:'current'});assert.equal(off.cwd,fs.realpathSync(source));assert.equal(off.workspace,undefined);
  runs.start({...params,requestId:'after-disable',prompt:'Continue the same conversation in the original directory'});
  const secondDeadline=Date.now()+15000;while(runs.active.size&&Date.now()<secondDeadline)await new Promise(resolve=>setTimeout(resolve,20));
  const second=store.snapshot('task');assert.equal(runs.active.size,0);assert.equal(second.status,'idle',JSON.stringify(second.lastError));
  assert.equal(requests,7);assert.equal(store.record('task').history.file,firstFile);assert.ok(second.messages.some(message=>message.text==='Create the fixture'));
  await worktrees.configure({sessionId:'task',workspaceMode:'worktree'});
  runs.start({...params,requestId:'after-reenable',prompt:'Continue again in the retained Worktree'});
  const thirdDeadline=Date.now()+15000;while(runs.active.size&&Date.now()<thirdDeadline)await new Promise(resolve=>setTimeout(resolve,20));
  const third=store.snapshot('task');assert.equal(runs.active.size,0);assert.equal(third.status,'idle',JSON.stringify(third.lastError));
  assert.equal(requests,8);assert.equal(store.record('task').history.file,firstFile);assert.ok(third.messages.some(message=>message.text.includes('original directory')));

});
