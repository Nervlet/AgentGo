import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { CommandJobService, commandDirectory, terminalCommandStates } from '../src/command-jobs.mjs';
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
async function finished(service,id) {for(let n=0;n<150;n++){const value=service.read({jobId:id}).commandJob;if(terminalCommandStates.has(value.status))return value;await delay(40);}throw Error('job did not finish');}
function setup(t){const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-command-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));return {root,service:new CommandJobService(root)};}
const start=(service,root,command,extra={})=>service.start({jobId:'job-test',sourceSessionId:'global-test',command,cwd:root,...extra});
test('command persists across service replacement, pages unicode output and never repeats an accepted command',async t=>{
 const {root,service}=setup(t);start(service,root,'printf "开始\\n"; sleep 0.1; printf "结束\\n"; printf x >> once');
 const next=new CommandJobService(root);const done=await finished(next,'job-test');assert.equal(done.status,'completed');assert.equal(done.exitCode,0);assert.equal(done.output,'开始\n结束\n');
 const first=next.read({jobId:'job-test',limit:3}).commandJob;const second=next.read({jobId:'job-test',offset:first.nextOffset}).commandJob;assert.equal(first.output+second.output,done.output);
 assert.equal(start(next,root,'printf "开始\\n"; sleep 0.1; printf "结束\\n"; printf x >> once').duplicate,true);assert.equal(fs.readFileSync(path.join(root,'once'),'utf8'),'x');
 assert.throws(()=>start(next,root,'touch wrong'),{code:'JOB_CONFLICT'});assert.throws(()=>next.read({jobId:'../escape'}),{code:'INVALID_ARGUMENT'});
});
test('cancel and timeout stop the process group before reporting completion',async t=>{
 const {root,service}=setup(t);start(service,root,'sleep 30; touch should-not-exist');await delay(100);
 assert.ok(['cancel_requested','cancelled'].includes(service.cancel({jobId:'job-test'}).commandJob.status));
 assert.equal((await finished(service,'job-test')).status,'cancelled');assert.equal(fs.existsSync(path.join(root,'should-not-exist')),false);
 start(service,root,'sleep 30; touch timeout-escaped',{jobId:'job-timeout',timeoutSeconds:1});const timed=await finished(service,'job-timeout');assert.equal(timed.status,'failed');assert.match(timed.error,/超时/);assert.equal(fs.existsSync(path.join(root,'timeout-escaped')),false);
});
test('nonzero exits retain output, oversized output is bounded, and unknown jobs cannot be cancelled by PID',async t=>{
 const {root,service}=setup(t);start(service,root,'printf failure >&2; exit 7');const failed=await finished(service,'job-test');assert.equal(failed.exitCode,7);assert.equal(failed.output,'failure');
 start(service,root,'head -c 2500000 /dev/zero',{jobId:'job-large'});const large=await finished(service,'job-large');assert.equal(large.truncated,true);assert.ok(fs.statSync(path.join(root,'command-jobs/job-large/output.txt')).size<=2*1024*1024);
 assert.throws(()=>service.cancel({jobId:'missing'}),{code:'JOB_NOT_FOUND'});assert.throws(()=>commandDirectory('/nonexistent-agentgo-path'),{code:'DIRECTORY_NOT_FOUND'});assert.throws(()=>commandDirectory('relative'),{code:'INVALID_ARGUMENT'});
});
test('a request can be reconciled after its original working directory is removed',async t=>{
 const {root,service}=setup(t);const cwd=path.join(root,'workspace');fs.mkdirSync(cwd);start(service,cwd,'printf done');await finished(service,'job-test');fs.rmdirSync(cwd);
 assert.equal(start(service,cwd,'printf done').duplicate,true);
});
