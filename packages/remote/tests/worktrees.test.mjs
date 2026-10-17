import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {nativeHistory} from './native-history-fixture.mjs';
import {RunService} from '../src/run-service.mjs';
import {EventStore} from '../src/event-store.mjs';
import {WorktreeService} from '../src/worktree-service.mjs';
import {command,git,gitIdentity,initializationPreview,initializeWorkspace} from '../src/workspace-git.mjs';
const receipt={status:'complete',summary:'Implement requested change',verificationCommand:'git diff --check'};
async function fixture(t,options={}){
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-worktree-'));
  t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
  const source=path.join(root,'project');fs.mkdirSync(source);
  await git(source,['init','-b','main']);
  await git(source,['config','user.name','Test']);await git(source,['config','user.email','test@localhost']);
  fs.writeFileSync(path.join(source,'shared.txt'),'base\n');fs.writeFileSync(path.join(source,'.gitignore'),'ignored/\n');
  await git(source,['add','.']);await git(source,['commit','-m','Initial'],{env:gitIdentity});
  const store=new EventStore(path.join(root,'data'));const manager=new WorktreeService(store,{waitMs:10,waitLimitMs:30000,...options});
  const session=async(id='s1')=>{store.ensure({sessionId:id,cwd:source,projectId:'p'});return manager.configure({sessionId:id,workspaceMode:'worktree'});};
  return {root,source,store,manager,session};
}
test('worktree preparation is idempotent, preserves the shared checkout, and survives a lost reply',async t=>{
  const {source,store,manager,session,root}=await fixture(t);
  fs.writeFileSync(path.join(source,'shared.txt'),'unsaved original\n');
  const [a,b]=await Promise.all([session(),manager.configure({sessionId:'s1',workspaceMode:'worktree'})]);
  assert.equal(a.cwd,b.cwd);assert.notEqual(a.cwd,source);assert.equal(a.workspace.autoMerge,true);
  assert.equal(fs.readFileSync(path.join(a.cwd,'shared.txt'),'utf8'),'base\n');
  assert.equal(fs.readFileSync(path.join(source,'shared.txt'),'utf8'),'unsaved original\n');
  const reopened=new EventStore(path.join(root,'data'));
  assert.equal(reopened.ensure({sessionId:'s1',cwd:source}).cwd,a.cwd);
  assert.equal(store.snapshot('s1').workspace.targetBranch,'main');
});
test('completed task verifies then lands one recoverable commit, and a second turn merges without old changes',async t=>{
  const {source,store,manager,session}=await fixture(t);const snapshot=await session();
  fs.writeFileSync(path.join(snapshot.cwd,'a.txt'),'first\n');
  await manager.integrate('s1','run1',receipt);
  assert.equal(store.snapshot('s1').workspace.state,'merged');
  assert.equal(fs.readFileSync(path.join(source,'a.txt'),'utf8'),'first\n');
  const first=store.snapshot('s1').workspace.lastCommit;
  assert.equal((await git(source,['rev-list','--count','HEAD'])).trim(),'2');
  fs.writeFileSync(path.join(snapshot.cwd,'b.txt'),'second\n');
  await manager.integrate('s1','run2',{...receipt,summary:'Second change'});
  assert.equal(store.snapshot('s1').workspace.state,'merged');
  assert.equal(fs.readFileSync(path.join(source,'b.txt'),'utf8'),'second\n');
  assert.notEqual(store.snapshot('s1').workspace.lastCommit,first);
  assert.equal((await git(source,['rev-list','--count','HEAD'])).trim(),'3');
});
test('normal model completion without a completion receipt never lands changes',async t=>{
  const {source,store,manager,session}=await fixture(t);const s=await session();
  fs.writeFileSync(path.join(s.cwd,'new.txt'),'pending');
  await manager.integrate('s1','r1',undefined);
  assert.equal(store.snapshot('s1').workspace.state,'attention');
  assert.equal(fs.existsSync(path.join(source,'new.txt')),false);
});
test('manual review retains a complete receipt until explicit integration',async t=>{
  const {source,store,manager,session}=await fixture(t);const s=await session();
  await manager.configure({sessionId:'s1',workspaceMode:'worktree',autoMerge:false});
  fs.writeFileSync(path.join(s.cwd,'new.txt'),'reviewed');
  await manager.integrate('s1','r1',receipt);
  assert.equal(store.snapshot('s1').workspace.state,'review');assert.equal(fs.existsSync(path.join(source,'new.txt')),false);
  await manager.integrate('s1','r2',store.snapshot('s1').workspace.receipt,{force:true});
  assert.equal(fs.readFileSync(path.join(source,'new.txt'),'utf8'),'reviewed');
});
test('two parallel sessions integrate serially against the current target and both changes survive',async t=>{
  const {source,manager,session,store}=await fixture(t);const a=await session('a'),b=await session('b');
  fs.writeFileSync(path.join(a.cwd,'a.txt'),'A');fs.writeFileSync(path.join(b.cwd,'b.txt'),'B');
  await Promise.all([manager.integrate('a','ra',receipt),manager.integrate('b','rb',receipt)]);
  assert.equal(store.snapshot('a').workspace.state,'merged');assert.equal(store.snapshot('b').workspace.state,'merged');
  assert.equal(fs.readFileSync(path.join(source,'a.txt'),'utf8'),'A');assert.equal(fs.readFileSync(path.join(source,'b.txt'),'utf8'),'B');
});
test('verification failure is repaired in the isolated worktree before the target changes',async t=>{
  const {source,manager,session,store}=await fixture(t);const s=await session();
  fs.writeFileSync(path.join(s.cwd,'a.txt'),'bad');let repairs=0;
  const check={...receipt,verificationCommand:"test \"$(cat a.txt)\" = good"};
  await manager.integrate('s1','r1',check,{repair:async prompt=>{
    repairs++;assert.match(prompt,/verification failed/);assert.equal(fs.existsSync(path.join(source,'a.txt')),false);
    fs.writeFileSync(path.join(s.cwd,'a.txt'),'good');return check;
  }});
  assert.equal(repairs,1);assert.equal(store.snapshot('s1').workspace.state,'merged');assert.equal(fs.readFileSync(path.join(source,'a.txt'),'utf8'),'good');
});
test('merge conflicts are repaired using the same session and a user decision retains both branches',async t=>{
  const {source,manager,session,store}=await fixture(t);const a=await session('a'),b=await session('b');
  fs.writeFileSync(path.join(a.cwd,'shared.txt'),'A\n');await manager.integrate('a','ra',receipt);
  fs.writeFileSync(path.join(b.cwd,'shared.txt'),'B\n');let repairs=0;
  await manager.integrate('b','rb',receipt,{repair:async prompt=>{
    repairs++;assert.match(prompt,/latest target branch/);
    return {status:'needs_input',summary:'这两个需求互斥，请选择 A 或 B',verificationCommand:''};
  }});
  assert.equal(repairs,1);assert.equal(store.snapshot('b').workspace.state,'attention');
  assert.match(store.snapshot('b').workspace.message,/互斥/);assert.equal(fs.readFileSync(path.join(source,'shared.txt'),'utf8'),'A\n');
  // A subsequent explicit decision resolves the retained conflict, then resumes safely.
  fs.writeFileSync(path.join(b.cwd,'shared.txt'),'A and B\n');await git(b.cwd,['add','shared.txt']);
  await manager.integrate('b','rb2',receipt);
  assert.equal(store.snapshot('b').workspace.state,'merged');assert.equal(fs.readFileSync(path.join(source,'shared.txt'),'utf8'),'A and B\n');
});
test('dirty target queues automatically and continues after the unrelated edit is saved',async t=>{
  const {source,manager,session,store}=await fixture(t);const s=await session();
  fs.writeFileSync(path.join(s.cwd,'a.txt'),'A');fs.writeFileSync(path.join(source,'other.txt'),'external');
  let release;const waiting=new Promise(resolve=>{release=resolve;});
  store.on('event',event=>{if(event.type==='session.workspace'&&event.data.workspace.message.includes('未提交'))release();});
  const integration=manager.integrate('s1','r',receipt);await waiting;
  assert.throws(()=>manager.assertAvailable(source,'another'),{code:'WORKSPACE_INTEGRATING'});
  assert.equal(fs.existsSync(path.join(source,'a.txt')),false);
  await git(source,['add','other.txt']);await git(source,['commit','-m','Other work']);
  await integration;assert.equal(store.snapshot('s1').workspace.state,'merged');
  assert.equal(fs.readFileSync(path.join(source,'other.txt'),'utf8'),'external');
});
test('stopping while queued retains changes and releases the target reservation',async t=>{
  const {source,manager,session,store}=await fixture(t,{busy:()=>true});const s=await session();
  fs.writeFileSync(path.join(s.cwd,'a.txt'),'A');const controller=new AbortController();
  const integration=manager.integrate('s1','r',receipt,{signal:controller.signal});
  await new Promise(resolve=>setTimeout(resolve,70));controller.abort();await assert.rejects(integration);
  assert.equal(store.snapshot('s1').workspace.state,'attention');assert.equal(manager.reservations.size,0);
  assert.equal(fs.existsSync(path.join(source,'a.txt')),false);assert.equal(fs.readFileSync(path.join(s.cwd,'a.txt'),'utf8'),'A');
});
test('recovery observes a landed commit instead of repeating a possibly completed operation',async t=>{
  const {root,source,manager,session,store}=await fixture(t);const s=await session();
  fs.writeFileSync(path.join(s.cwd,'a.txt'),'A');await manager.integrate('s1','r',receipt);
  const commit=store.snapshot('s1').workspace.lastCommit;
  manager.update('s1',null,{state:'merging',pendingCommit:commit,lastCommit:undefined});
  const reopened=new EventStore(path.join(root,'data')),next=new WorktreeService(reopened);await next.recover();
  assert.equal(reopened.snapshot('s1').workspace.state,'merged');assert.equal(reopened.snapshot('s1').workspace.lastCommit,commit);
  assert.equal((await git(source,['rev-list','--count','HEAD'])).trim(),'2');
});
test('undo creates a new verified commit while preserving changes landed later',async t=>{
  const {source,manager,session,store}=await fixture(t);const s=await session();
  fs.writeFileSync(path.join(s.cwd,'a.txt'),'A');await manager.integrate('s1','r1',receipt);
  fs.writeFileSync(path.join(source,'later.txt'),'later');await git(source,['add','later.txt']);await git(source,['commit','-m','Later']);
  await manager.integrate('s1','r2',undefined,{action:'revert',force:true});
  assert.equal(store.snapshot('s1').workspace.state,'merged');assert.equal(store.snapshot('s1').workspace.lastAction,'revert');
  assert.equal(fs.existsSync(path.join(source,'a.txt')),false);assert.equal(fs.readFileSync(path.join(source,'later.txt'),'utf8'),'later');
});
test('worktree cleanup refuses unmerged work and preserves the integration branch after safe removal',async t=>{
  const {manager,session,store,source}=await fixture(t);const s=await session();
  fs.writeFileSync(path.join(s.cwd,'a.txt'),'A');await assert.rejects(manager.remove('s1'),{code:'WORKSPACE_UNMERGED'});
  await manager.integrate('s1','r1',receipt);await manager.remove('s1');
  assert.equal(fs.existsSync(s.cwd),false);assert.equal(fs.readFileSync(path.join(source,'a.txt'),'utf8'),'A');
  assert.ok(await git(source,['rev-parse','refs/heads/'+store.snapshot('s1').workspace.branch]));
});
test('non-Git initialization commits only the reviewed selection and excludes secrets',async t=>{
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-git-init-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
  fs.writeFileSync(path.join(root,'a.txt'),'A');fs.writeFileSync(path.join(root,'b.txt'),'B');fs.writeFileSync(path.join(root,'.env'),'SECRET');
  const preview=await initializationPreview(root);
  assert.deepEqual(preview.files.sort(),['a.txt','b.txt']);assert.equal(fs.existsSync(path.join(root,'.git')),false);
  await initializeWorkspace(root,{...preview,files:['a.txt']});
  assert.deepEqual((await git(root,['ls-files'])).trim().split('\n'),['.gitignore','a.txt']);
});

test('ordinary questions with a clean worktree stay ready without a completion claim',async t=>{
  const {manager,store,session,source}=await fixture(t);await session();await manager.integrate('s1','question',undefined);
  assert.equal(store.snapshot('s1').workspace.state,'ready');
  fs.writeFileSync(path.join(source,'other.txt'),'another session');await git(source,['add','other.txt']);
  await git(source,['commit','-m','Other task'],{env:gitIdentity});
  await manager.integrate('s1','question2',undefined);assert.equal(store.snapshot('s1').workspace.state,'ready');
});
test('changed target branch refuses integration and preserves both working directories',async t=>{
  const {manager,store,session,source}=await fixture(t);const s=await session();
  fs.writeFileSync(path.join(s.cwd,'mine.txt'),'keep');await git(source,['switch','-c','other']);
  await manager.integrate('s1','run',receipt);
  assert.equal(store.snapshot('s1').workspace.state,'attention');assert.equal(fs.existsSync(path.join(source,'mine.txt')),false);
  assert.equal(fs.readFileSync(path.join(s.cwd,'mine.txt'),'utf8'),'keep');
});
test('cancelled verification kills its shell descendants before they can mutate files',async t=>{
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-cancel-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
  const controller=new AbortController();
  const running=command('/bin/sh',['-c','(sleep 0.4; touch escaped) & wait'],root,{signal:controller.signal});
  setTimeout(()=>controller.abort(),100);await assert.rejects(running);
  await new Promise(resolve=>setTimeout(resolve,600));assert.equal(fs.existsSync(path.join(root,'escaped')),false);
});
test('initialization uses edited ignore rules and refuses a symlink ignore file',async t=>{
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-ignore-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
  fs.writeFileSync(path.join(root,'.gitignore'),'keep.txt\n');fs.writeFileSync(path.join(root,'keep.txt'),'keep');fs.writeFileSync(path.join(root,'secret.key'),'secret');
  const preview=await initializationPreview(root,'*.key\n');assert.deepEqual(preview.files,['keep.txt']);
  fs.unlinkSync(path.join(root,'.gitignore'));fs.symlinkSync('keep.txt',path.join(root,'.gitignore'));
  await assert.rejects(()=>initializationPreview(root),{code:'WORKSPACE_IGNORE'});
});

test('undo refuses committed but unintegrated work and retains the successful verification receipt',async t=>{
  const {manager,session,source,store}=await fixture(t);const s=await session();
  fs.writeFileSync(path.join(s.cwd,'a.txt'),'first');await manager.integrate('s1','first',receipt);
  fs.writeFileSync(path.join(s.cwd,'new.txt'),'unfinished');
  await manager.integrate('s1','failed',{...receipt,verificationCommand:'false'});
  assert.equal(store.snapshot('s1').workspace.lastReceipt.verificationCommand,receipt.verificationCommand);
  await manager.integrate('s1','undo',undefined,{action:'revert',force:true});
  assert.equal(store.snapshot('s1').workspace.state,'attention');assert.match(store.snapshot('s1').workspace.message,/未合入/);
  assert.equal(fs.existsSync(path.join(source,'a.txt')),true);assert.equal(fs.existsSync(path.join(source,'new.txt')),false);
});

test('Worktree toggling keeps existing history, dirty files and settings across restart and reconnect',async t=>{
 const {source,store,manager,root}=await fixture(t);store.ensure({sessionId:'toggle',cwd:source,projectId:'p'});
 const native=nativeHistory(store.directory('toggle'),source);native.user('Existing conversation');native.assistant([{type:'text',text:'Existing answer'}]);
 const original=fs.readFileSync(native.file);const on=await manager.configure({sessionId:'toggle',workspaceMode:'worktree',autoMerge:false});
 assert.equal(on.messages.length,2);assert.equal(on.historyCwd,fs.realpathSync(source));fs.writeFileSync(path.join(on.cwd,'unfinished.txt'),'keep my changes');
 const off=await manager.configure({sessionId:'toggle',workspaceMode:'current'});assert.equal(off.cwd,fs.realpathSync(source));assert.equal(off.workspace,undefined);assert.equal(off.retainedWorkspace.autoMerge,false);assert.equal(off.messages.length,2);
 assert.equal(store.ensure({sessionId:'toggle',cwd:on.cwd}).cwd,fs.realpathSync(source));
 const reopened=new EventStore(path.join(root,'data')),again=new WorktreeService(reopened);
 assert.equal(reopened.snapshot('toggle').messages.length,2);
 const resumed=await again.configure({sessionId:'toggle',workspaceMode:'worktree'});assert.equal(resumed.cwd,on.cwd);assert.equal(resumed.workspace.autoMerge,false);assert.equal(resumed.retainedWorkspace,undefined);
 assert.equal(fs.readFileSync(path.join(resumed.cwd,'unfinished.txt'),'utf8'),'keep my changes');assert.deepEqual(fs.readFileSync(native.file),original);
 await again.configure({sessionId:'toggle',workspaceMode:'current'});
 const runs=new RunService(reopened,{worktrees:again});t.after(()=>runs.shutdown());
 await assert.rejects(()=>runs.deleteSession({sessionId:'toggle',projectId:'p',cwd:source}),{code:'WORKSPACE_UNMERGED'});
 assert.ok(fs.existsSync(native.file));assert.ok(fs.existsSync(on.cwd));
});
test('a retained worktree reopens for a repository with a submodule while integration stays blocked',async t=>{
 const {source,store,manager}=await fixture(t);
 const head=(await git(source,['rev-parse','HEAD'])).trim();
 await git(source,['update-index','--add','--cacheinfo','160000',head,'vendor/sub']);
 await git(source,['commit','-m','Add submodule link'],{env:gitIdentity});
 store.ensure({sessionId:'submodule',cwd:source,projectId:'p'});
 const on=await manager.configure({sessionId:'submodule',workspaceMode:'worktree'});
 const off=await manager.configure({sessionId:'submodule',workspaceMode:'current'});
 assert.equal(off.cwd,fs.realpathSync(source));assert.equal(off.workspace,undefined);
 const resumed=await manager.configure({sessionId:'submodule',workspaceMode:'worktree'});
 assert.equal(resumed.cwd,on.cwd);assert.equal(resumed.workspace.targetBranch,'main');
 assert.match(await git(on.cwd,['ls-files','--stage']),/^160000 /m);
 await assert.rejects(()=>manager.validateBinding(manager.state('submodule'),undefined),{code:'WORKSPACE_SUBMODULE'});
 await manager.integrate('submodule','run',receipt,{force:true});
 assert.equal(manager.state('submodule').state,'attention');
 assert.match(manager.state('submodule').message,/子模块/);
});
test('Worktree history first created inside the checkout survives switching back without rewriting it',async t=>{
 const {source,store,manager,session,root}=await fixture(t);const on=await session();
 const native=nativeHistory(store.directory('s1'),on.cwd);native.user('Worktree conversation');const before=fs.readFileSync(native.file);
 const off=await manager.configure({sessionId:'s1',workspaceMode:'current'});assert.equal(off.cwd,fs.realpathSync(source));assert.equal(off.historyCwd,on.cwd);assert.equal(off.messages[0].text,'Worktree conversation');
 const reopened=new EventStore(path.join(root,'data'));assert.equal(reopened.snapshot('s1').messages[0].text,'Worktree conversation');
 const runs=new RunService(store,{worktrees:manager});t.after(()=>runs.shutdown());
 const fork=await runs.forkSessionAt({sourceSessionId:'s1',targetSessionId:'fork',messageId:off.messages[0].id});
 assert.equal(fork.snapshot.cwd,fs.realpathSync(source));assert.equal(fork.snapshot.workspace,undefined);assert.equal(fork.draft,'Worktree conversation');
 await manager.configure({sessionId:'s1',workspaceMode:'worktree'});assert.deepEqual(fs.readFileSync(native.file),before);
 store.record('s1').snapshot.activeRunId='running';await assert.rejects(()=>manager.configure({sessionId:'s1',workspaceMode:'current'}),{code:'RUN_ACTIVE'});
 assert.equal(store.snapshot('s1').cwd,on.cwd);
});
