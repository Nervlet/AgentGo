import test from 'node:test';
import assert from 'node:assert/strict';
import {loadEts} from '../helpers/ets-loader.mjs';
const {applyAgentEvent,validAgentQueue,validAgentUsage,validAgentActivity}=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
const when='2026-09-15T00:00:00Z';
const base=()=>({sessionId:'task-features',cwd:'/project',projectId:'project',title:'Task',status:'running',activeRunId:'run-features',latestSeq:1,updatedAt:when,messages:[{id:'user-first',role:'user',text:'Start',runId:'run-features',createdAt:when}]});
const event=(type,data,seq=2,runId='run-features')=>({sessionId:'task-features',runId,seq,type,time:when,data});
const queued=()=>({requestId:'queue-feature',runId:'run-features',mode:'followUp',prompt:'Then inspect tests',status:'queued'});
const usage=()=>({tokens:{input:12,output:9,cacheRead:20,cacheWrite:4,total:45},cost:0.001,contextUsage:{tokens:45,contextWindow:128000,percent:0.035}});
test('queue and usage updates preserve existing conversation identity and replay only once',()=>{
 const previous=base(),queue=[queued()];
 const next=applyAgentEvent(previous,event('session.queue',{queue}));
 assert.strictEqual(next.messages,previous.messages);assert.notStrictEqual(next.queue,queue);
 queue[0].prompt='mutated';assert.equal(next.queue[0].prompt,'Then inspect tests');
 assert.strictEqual(applyAgentEvent(next,event('session.queue',{queue})),next);
 const updated=applyAgentEvent(next,event('session.usage',{usage:usage()},3));
 assert.strictEqual(updated.messages,previous.messages);assert.equal(updated.queue[0].requestId,'queue-feature');
 assert.equal(updated.usage.tokens.cacheRead,20);assert.equal(updated.usage.cost,0.001);
});
test('queued input enters the transcript only when Pi consumes it, and can receive context after run ends',()=>{
 let snapshot=applyAgentEvent(base(),event('session.queue',{queue:[queued()]}));
 assert.equal(snapshot.messages.length,1);
 snapshot=applyAgentEvent(snapshot,event('message.user',{messageId:'user-queued',text:'Then inspect tests',requestId:'queue-feature'},3));
 assert.equal(snapshot.messages.length,2);assert.equal(snapshot.messages[1].role,'user');
 snapshot=applyAgentEvent(snapshot,event('run.completed',{},4));
 snapshot=applyAgentEvent(snapshot,event('message.context',{messageId:'user-queued',piEntryId:'pi-true-entry'},5));
 assert.equal(snapshot.messages[1].piEntryId,'pi-true-entry');assert.equal(snapshot.status,'idle');
 assert.throws(()=>applyAgentEvent(snapshot,event('message.context',{messageId:'missing',piEntryId:'bad'},6)),/标识冲突/);
});
test('manual compaction carries no fabricated user message and activity retains summary',()=>{
 const idle={...base(),status:'idle',activeRunId:null};
 let snapshot=applyAgentEvent(idle,event('run.started',{operation:'compact',requestId:'compact-id'}));
 assert.equal(snapshot.messages.length,1);
 snapshot=applyAgentEvent(snapshot,event('session.activity',{activity:{type:'compacting',message:'整理上下文'}},3));
 assert.equal(snapshot.activity.type,'compacting');
 snapshot=applyAgentEvent(snapshot,event('session.activity',{activity:{type:'idle',summary:'Preserved decisions',tokensBefore:900,tokensAfter:100}},4));
 assert.equal(snapshot.activity.summary,'Preserved decisions');assert.equal(snapshot.activity.tokensAfter,100);
});
test('retry status and unknown context are valid while malformed metadata cannot enter state',()=>{
 assert.equal(validAgentUsage({...usage(),contextUsage:{tokens:null,contextWindow:128000,percent:null}}),true);
 assert.equal(validAgentActivity({type:'retrying',attempt:1,maxAttempts:2,delayMs:2000,message:'Retrying'}),true);
 for(const patch of [{cost:-1},{tokens:{input:NaN}}, {contextUsage:{tokens:1,contextWindow:0,percent:1}}])
  assert.equal(validAgentUsage({...usage(),...patch}),false);
 for(const patch of [{status:'unknown'},{status:'sending'},{prompt:''},{mode:'other'}])
  assert.equal(validAgentQueue([{...queued(),...patch}]),false);
 assert.equal(validAgentQueue([queued(),queued()]),false);
 assert.equal(validAgentActivity({type:'retrying',delayMs:-1}),false);
 assert.throws(()=>applyAgentEvent(base(),event('session.queue',{queue:[{...queued(),status:'unknown'}]})),/队列无效/);
 assert.throws(()=>applyAgentEvent(base(),event('session.usage',{usage:{...usage(),cost:NaN}})),/用量无效/);
 assert.throws(()=>applyAgentEvent(base(),event('session.activity',{activity:{type:'guessing'}})),/状态无效/);
});
