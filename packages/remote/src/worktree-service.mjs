import fs from 'node:fs';
import path from 'node:path';
import {setTimeout as delay} from 'node:timers/promises';
import {identifier, fail, RemoteError} from './errors.mjs';
import {canonicalCwd, privateDirectory} from './paths.mjs';
import {PiHistory} from './pi-history.mjs';
import {git, command, gitIdentity, inside, digest, atomicJson, inspectWorkspace, initializeWorkspace, tryGitLock} from './workspace-git.mjs';

export const worktreeStates=['ready','working','verifying','queued','merging','repairing','merged','review','attention'];
export function completionReceipt(value){
  if(!value||!['complete','needs_input'].includes(value.status)||typeof value.summary!=='string'||!value.summary.trim()||
    value.summary.length>2000||typeof value.verificationCommand!=='string'||value.verificationCommand.length>4000||value.verificationCommand.includes('\0'))
    fail('WORKSPACE_RECEIPT','任务完成信息不完整，改动已保留');
  return {status:value.status,summary:value.summary,verificationCommand:value.verificationCommand.trim()};
}
const repairPrompt=(message,details)=>`The isolated task could not be integrated yet. ${message}\n${details}\nResolve only mechanical conflicts or defects without discarding either task's intended behavior. If product requirements conflict, call agentgo_finish_task with status needs_input and explain the decision in the user's language. Do not modify the target checkout, switch branches, push, or merge into the target branch yourself. When ready, call agentgo_finish_task with status complete and a reproducible verificationCommand. Keep your response in the user's requested language.`;

export class WorktreeService {
  constructor(store,{busy=()=>false,waitMs=1000,waitLimitMs=15*60*1000,verifyTimeoutMs=5*60*1000}={}){
    this.store=store;this.busy=busy;this.waitMs=waitMs;this.waitLimitMs=waitLimitMs;this.verifyTimeoutMs=verifyTimeoutMs;
    this.root=privateDirectory(path.join(path.dirname(store.root),'worktrees'));
    this.records=privateDirectory(path.join(path.dirname(store.root),'worktree-records'));
    this.preparing=new Map();this.reservations=new Map();this.integrating=new Set();
  }
  state(sessionId){return this.store.record(sessionId).snapshot.workspace;}
  update(sessionId,runId,patch){
    const workspace={...this.state(sessionId),...patch};
    this.store.append(sessionId,runId,'session.workspace',{workspace});return workspace;
  }
  assertAvailable(cwd,sessionId){
    const directory=canonicalCwd(cwd);
    for(const [root,owner] of this.reservations)if(owner!==sessionId&&(inside(root,directory)||inside(directory,root)))
      fail('WORKSPACE_INTEGRATING','此目录正在合入其他会话的改动，请稍后发送');
  }
  async initialize(params){
    const id=identifier(params.sessionId);
    if(this.preparing.has(id))fail('WORKSPACE_BUSY','工作区正在设置');
    const current=this.store.record(id).snapshot;
    if(current.activeRunId||this.integrating.has(id))fail('RUN_ACTIVE','请先结束当前任务');
    this.assertAvailable(current.cwd);
    if(this.busy(current.cwd,id))fail('RUN_ACTIVE','目录正在使用，请稍后启用 Git');
    this.reservations.set(current.cwd,id);
    const job=initializeWorkspace(current.cwd,params);this.preparing.set(id,job);
    try{return await job;}finally{this.preparing.delete(id);this.reservations.delete(current.cwd);}
  }
  async configure(params){
    const id=identifier(params.sessionId);
    while(this.preparing.has(id))await this.preparing.get(id);
    const job=this.prepare(params);this.preparing.set(id,job);
    try{return await job;}finally{if(this.preparing.get(id)===job)this.preparing.delete(id);}
  }
  async prepare(params){
    const id=identifier(params.sessionId),record=this.store.record(id),current=record.snapshot;
    if(current.activeRunId||this.integrating.has(id))fail('RUN_ACTIVE','请等待任务结束后再修改工作区');
    if(params.autoMerge!==undefined&&typeof params.autoMerge!=='boolean')fail('INVALID_ARGUMENT','自动合入设置无效');
    if(!['worktree','current'].includes(params.workspaceMode))fail('INVALID_ARGUMENT','Choose a valid workspace mode.');
    this.assertAvailable(current.cwd,id);
    if(params.workspaceMode==='current'){
      if(!current.workspace)return this.store.snapshot(id);
      const cwd=canonicalCwd(current.workspace.sourceCwd);
      this.assertAvailable(cwd,id);
      return this.switchDirectory(id,cwd,undefined,current.workspace);
    }
    if(current.workspace){
      if(params.autoMerge!==undefined)this.update(id,null,{autoMerge:params.autoMerge});
      return this.store.snapshot(id);
    }
    const file=path.join(this.records,id+'.json');
    let workspace;
    if(current.retainedWorkspace)workspace=structuredClone(current.retainedWorkspace);
    else if(fs.existsSync(file))workspace=JSON.parse(fs.readFileSync(file,'utf8'));
    else{
      const info=await inspectWorkspace(current.cwd);
      if(!info.git)fail('WORKSPACE_NEEDS_GIT','使用 Worktree 需要先启用 Git');
      if(!info.head)fail('WORKSPACE_NEEDS_COMMIT','请先建立首次提交，作为 Worktree 的起点');
      if(!info.branch)fail('WORKSPACE_NEEDS_BRANCH','请先选择一个目标分支，再创建 Worktree');
      const repository=(await git(info.root,['rev-parse','--path-format=absolute','--git-common-dir'])).trim();
      const branch='agentgo/'+digest(this.root).slice(0,8)+'-'+id;
      workspace={mode:'worktree',sourceCwd:current.cwd,sourceRoot:info.root,root:path.join(this.root,id),repository,
        branch,targetBranch:info.branch,baseCommit:info.head,autoMerge:params.autoMerge!==false,state:'ready',message:'独立工作区已就绪'};
      atomicJson(file,workspace);
    }
    if(workspace.sourceCwd!==current.cwd)fail('SESSION_CONFLICT','工作区创建记录与当前目录不一致');
    if(current.retainedWorkspace&&!fs.existsSync(workspace.root))fail('WORKSPACE_CHANGED','The retained Worktree directory is missing. Check its location before switching back.');
    if(!fs.existsSync(workspace.root))await git(workspace.sourceRoot,['worktree','add','-b',workspace.branch,workspace.root,workspace.baseCommit]);
    const actual=await inspectWorkspace(workspace.root);
    if(actual.root!==workspace.root||actual.branch!==workspace.branch)fail('WORKSPACE_CHANGED','工作区目录已被其他分支占用');
    if(current.retainedWorkspace)await this.validateBinding(workspace,undefined,{integration:false});
    if(params.autoMerge!==undefined)workspace.autoMerge=params.autoMerge;
    const cwd=path.join(workspace.root,path.relative(workspace.sourceRoot,workspace.sourceCwd));
    canonicalCwd(cwd);
    return this.switchDirectory(id,cwd,workspace,undefined);
  }
  switchDirectory(id,cwd,workspace,retainedWorkspace){
    const record=this.store.record(id);
    record.history.sync();
    const historyCwd=record.snapshot.historyCwd??(record.history.file?record.history.cwd:undefined);
    this.store.append(id,null,'session.workspace',{workspace,retainedWorkspace,cwd,historyCwd,workspaceMode:workspace?'worktree':'current'});
    record.history=new PiHistory(this.store.directory(id),cwd,{historyCwd});
    return this.store.snapshot(id);
  }
  async recover(){
    for(const item of this.store.sessions.values()){
      const w=item.snapshot.workspace;if(!w)continue;
      // A crash after Git advanced but before the acknowledgement must not integrate twice.
      if(w.pendingCommit){
        const landed=await git(w.sourceRoot,['merge-base','--is-ancestor',w.pendingCommit,'refs/heads/'+w.targetBranch]).then(()=>true,()=>false);
        if(landed){this.update(item.snapshot.sessionId,null,{state:'merged',message:'改动已合入 '+w.targetBranch,lastCommit:w.pendingCommit,
          lastAction:w.pendingAction??'integrate',lastReceipt:w.pendingReceipt??w.receipt,pendingCommit:undefined,pendingAction:undefined,pendingReceipt:undefined});continue;}
      }
      if(['working','verifying','queued','merging','repairing'].includes(w.state))
        this.update(item.snapshot.sessionId,null,{state:'attention',message:'运行已中断，改动保留在 Worktree，继续处理后再合入'});
    }
  }
  async validateBinding(w,options,{integration=true}={}){
    const source=await inspectWorkspace(w.sourceRoot),work=await inspectWorkspace(w.root);
    if(source.root!==w.sourceRoot||source.branch!==w.targetBranch||work.root!==w.root||work.branch!==w.branch)
      fail('WORKSPACE_CHANGED','工作目录或目标分支已变化，改动保留在 Worktree');
    const common=(await git(w.root,['rev-parse','--path-format=absolute','--git-common-dir'],options)).trim();
    if(common!==w.repository)fail('WORKSPACE_CHANGED','工作区已不属于原来的仓库');
    if(integration&&await git(w.root,['ls-files','--stage'],options).then(s=>s.split('\n').some(line=>line.startsWith('160000 '))))
      fail('WORKSPACE_SUBMODULE','此版本暂不自动合入包含子模块的仓库，改动已保留');
    return source;
  }
  async saveChanges(w,summary,options){
    if((await git(w.root,['diff','--name-only','--diff-filter=U'],options)).trim())fail('WORKSPACE_CONFLICT','尚有未解决的冲突');
    await git(w.root,['diff','--check'],options);
    // This directory is owned by one isolated session. Ignored files never enter its commit.
    await git(w.root,['add','-A','--','.'],options);
    await git(w.root,['diff','--cached','--check'],options);
    const dirty=await git(w.root,['diff','--cached','--quiet'],options).then(()=>false,error=>{if(error.code===1)return true;throw error;});
    const merging=fs.existsSync((await git(w.root,['rev-parse','--git-path','MERGE_HEAD'],options)).trim());
    if(dirty||merging)await git(w.root,['-c','commit.gpgSign=false','commit','-m',summary.slice(0,500)],{...options,env:gitIdentity});
    return (await git(w.root,['rev-parse','HEAD'],options)).trim();
  }
  async integrate(sessionId,runId,rawReceipt,{repair,signal,force=false,action='integrate'}={}){
    let w=this.state(sessionId);if(!w)return;
    if(this.integrating.has(sessionId))fail('WORKSPACE_BUSY','工作区正在合入');
    this.integrating.add(sessionId);
    const options={signal};let unlock,owner=false,attempt=0;
    const update=patch=>{w=this.update(sessionId,runId,patch);};
    const ask=async(message,details)=>{
      if(!repair||attempt>=2)fail('WORKSPACE_REPAIR_LIMIT','自动修复未通过，改动已保留；可继续说明需求后重试');
      update({state:'repairing',message:'正在修复冲突或验证问题',attempt:++attempt});
      const next=completionReceipt(await repair(repairPrompt(message,String(details).slice(-12000))));
      if(next.status!=='complete')fail('WORKSPACE_NEEDS_INPUT',next.summary);
      return next;
    };
    try{
      let receipt;
      if(action==='revert')receipt=w.lastReceipt;
      else if(rawReceipt)receipt=completionReceipt(rawReceipt);
      if(!receipt||receipt.status!=='complete'){
        if (!receipt && !(await git(w.root,['status','--porcelain'],options)).trim()) {
          const base=(await git(w.root,['merge-base','refs/heads/'+w.targetBranch,'HEAD'],options)).trim();
          if(await git(w.root,['diff','--quiet',base,'HEAD'],options).then(()=>true,()=>false)){
            update({state:w.lastCommit?'merged':'ready',message:w.lastCommit?'工作区成果已合入':'独立工作区已就绪'});return;
          }
        }
        update({state:'attention',message:receipt?.summary||'任务尚未确认完成，改动已保留',receipt});return;
      }
      update({receipt,lastRunId:runId,attempt:0});
      if(!w.autoMerge&&!force){update({state:'review',message:'改动已完成，等待审核后合入'});return;}
      update({state:'queued',message:'等待合入 '+w.targetBranch});
      const since=Date.now(),lockFile=path.join(w.repository,'agentgo-merge-'+digest(w.targetBranch).slice(0,16)+'.lock');
      while(!unlock){
        signal?.throwIfAborted();
        if(Date.now()-since>this.waitLimitMs)fail('WORKSPACE_WAIT','目标目录长时间忙碌，改动已保留；空闲后可继续合入');
        if(!this.reservations.has(w.sourceRoot)){unlock=tryGitLock(lockFile);if(unlock){this.reservations.set(w.sourceRoot,sessionId);owner=true;}}
        if(!unlock)await delay(this.waitMs,undefined,{signal});
      }
      let source;
      while(true){
        signal?.throwIfAborted();source=await this.validateBinding(w,options);
        if(!this.busy(w.sourceRoot,sessionId)&&!source.dirty)break;
        update({state:'queued',message:source.dirty?'目标目录有未提交修改，保存后将自动继续':'等待目标目录的任务结束'});
        if(Date.now()-since>this.waitLimitMs)fail('WORKSPACE_WAIT','目标目录暂不可用，改动已保留；处理后可继续合入');
        await delay(this.waitMs,undefined,{signal});
      }
      if(action==='revert'){
        if(!w.lastCommit||w.lastAction==='revert')fail('WORKSPACE_REVERT','没有可以撤销的合入');
        if((await git(w.root,['status','--porcelain'],options)).trim())fail('WORKSPACE_DIRTY','Worktree 中还有新改动，请先处理后再撤销');
        const base=(await git(w.root,['merge-base','refs/heads/'+w.targetBranch,'HEAD'],options)).trim();
        if(!await git(w.root,['diff','--quiet',base,'HEAD'],options).then(()=>true,()=>false))
          fail('WORKSPACE_UNMERGED','Worktree 还有未合入的成果，请先处理后再撤销');
        await git(w.root,['-c','commit.gpgSign=false','merge','--no-edit','--no-stat','refs/heads/'+w.targetBranch],{...options,env:gitIdentity});
        try{await git(w.root,['revert','--no-commit',w.lastCommit],options);}
        catch(error){receipt=await ask('Resolve this revert while preserving changes made after the original integration.',error.output);}
        receipt={...receipt,summary:'Revert AgentGo integration '+w.lastCommit.slice(0,12)};
      }
      for(let refresh=0;refresh<4;refresh++){
        signal?.throwIfAborted();
        source=await this.validateBinding(w,options);
        if(source.dirty||this.busy(w.sourceRoot,sessionId))fail('WORKSPACE_CHANGED','目标目录开始了新的修改，本次未合入');
        // Finish a previous interrupted merge only after the agent explicitly declared completion.
        try{await this.saveChanges(w,receipt.summary,options);}
        catch(error){receipt=await ask('Resolve all conflicts and invalid whitespace before integration.',error.output??error.message);await this.saveChanges(w,receipt.summary,options);}
        try{await git(w.root,['-c','commit.gpgSign=false','merge','--no-edit','--no-stat',source.head],{...options,env:gitIdentity});}
        catch(error){receipt=await ask('Integrate the latest target branch into this isolated worktree.',error.output);await this.saveChanges(w,receipt.summary,options);}
        update({state:'verifying',message:'正在验证合入结果',receipt});
        let verified=false;
        while(!verified){
          try{
            await git(w.root,['diff','--check'],options);
            if(!receipt.verificationCommand)fail('WORKSPACE_VERIFICATION','缺少可重复执行的验证命令');
            // The command is produced by the same authorized coding agent, never by directory inspection.
            await command('/bin/sh',['-c',receipt.verificationCommand],this.store.record(sessionId).snapshot.cwd,{...options,timeout:this.verifyTimeoutMs});
            if((await git(w.root,['status','--porcelain','--untracked-files=normal'],options)).trim())
              fail('WORKSPACE_CHECK_CHANGED_FILES','验证命令修改了待合入文件，请整理生成文件并重新验证');
            verified=true;
          }catch(error){
            signal?.throwIfAborted();receipt=await ask('The integration verification failed. Fix the issue and provide a verification command that succeeds without leaving uncommitted files.',error.output??error.message);
            await this.saveChanges(w,receipt.summary,options);update({state:'verifying',message:'正在重新验证',receipt});
          }
        }
        const tree=(await git(w.root,['rev-parse','HEAD^{tree}'],options)).trim();
        const current=await this.validateBinding(w,options);
        if(current.head!==source.head)continue;
        if(current.dirty||this.busy(w.sourceRoot,sessionId))fail('WORKSPACE_CHANGED','目标目录已开始修改，本次未合入');
        const targetTree=(await git(w.sourceRoot,['rev-parse',source.head+'^{tree}'],options)).trim();
        if(tree===targetTree){update({state:'merged',message:'工作区与 '+w.targetBranch+' 一致，没有需要合入的新改动'});return;}
        const commit=(await git(w.root,['commit-tree',tree,'-p',source.head],{...options,env:gitIdentity,input:receipt.summary+'\n\nAgentGo-Session: '+sessionId+'\nAgentGo-Run: '+runId+'\n'})).trim();
        await git(w.root,['update-ref','refs/agentgo/integrations/'+sessionId+'/'+runId,commit],options);
        // Persist the exact candidate before the one target mutation. Recovery checks this commit's ancestry.
        update({state:'merging',message:'正在合入 '+w.targetBranch,pendingCommit:commit,pendingAction:action,pendingReceipt:receipt});
        await git(w.sourceRoot,['-c','core.hooksPath=/dev/null','merge','--ff-only','--no-edit','--no-stat',commit],options);
        update({state:'merged',message:action==='revert'?'已撤销上次合入':'已合入 '+w.targetBranch,lastCommit:commit,lastAction:action,
          pendingCommit:undefined,pendingAction:undefined,pendingReceipt:undefined,lastReceipt:receipt,receipt});
        // Record the landed commit as an ancestor for the next turn without resetting or discarding files.
        await git(w.root,['-c','commit.gpgSign=false','merge','--no-edit','--no-stat',commit],{...options,env:gitIdentity}).catch(()=>{});
        return;
      }
      fail('WORKSPACE_TARGET_MOVING','目标分支持续更新，改动已保留，请稍后继续合入');
    }catch(error){
      if(w.state!=='merged')update({state:'attention',message:signal?.aborted?'已停止合入，改动保留在 Worktree':error instanceof RemoteError?error.message:'合入未完成，改动保留在 Worktree，请继续处理'});
      if(signal?.aborted)throw error;
    }finally{if(owner)this.reservations.delete(w.sourceRoot);unlock?.();this.integrating.delete(sessionId);}
  }
  async remove(sessionId){
    const snapshot=this.store.record(sessionId).snapshot,w=snapshot.workspace??snapshot.retainedWorkspace;if(!w)return;
    if(this.integrating.has(sessionId)||this.preparing.has(sessionId))fail('RUN_ACTIVE','工作区仍在处理中');
    if(!fs.existsSync(w.root)){fs.rmSync(path.join(this.records,sessionId+'.json'),{force:true});return;}
    await this.validateBinding(w);
    if((await git(w.root,['status','--porcelain','--untracked-files=all'])).trim())fail('WORKSPACE_UNMERGED','Worktree 还有未保存的改动，请先合入或保留会话');
    const different=await git(w.root,['diff','--quiet','refs/heads/'+w.targetBranch,'HEAD']).then(()=>false,()=>true);
    if(different)fail('WORKSPACE_UNMERGED','Worktree 还有未合入的成果，请先处理后再删除');
    await git(w.sourceRoot,['worktree','remove',w.root]);
    // Retain the branch and integration refs as recovery anchors; removal only reclaims the checkout.
    fs.rmSync(path.join(this.records,sessionId+'.json'),{force:true});
  }
}
