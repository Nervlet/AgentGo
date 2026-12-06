import {imageReferences,readImageInputs} from './image-input.mjs';
import fs from 'node:fs';
import { randomUUID, createHash } from 'node:crypto';
import { forkPiSession } from './pi-fork.mjs';
import { fork } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import {sdkAvailable} from './dependencies.mjs';
export {sdkAvailable};
import { fail, text, RemoteError } from './errors.mjs';
import { normalizeModel, normalizeCredential, modelChoiceKey, oauthAccountSubject } from './model.mjs';
import { workerEnvironment } from './environment.mjs';
const processAlive = pid => { try { process.kill(pid, 0); return true; } catch (error) { return error.code !== 'ESRCH'; } };
const workerFile = fileURLToPath(new URL('./worker.mjs', import.meta.url));
export class RunService {
  constructor(store, { workerFactory, resourceHome, worktrees, pluginEnvironment = () => ({}), maxWorkers = 3, stopTimeoutMs = 5000, sdkReady = sdkAvailable, forkSession = forkPiSession } = {}) {
    this.worktrees=worktrees;
    this.store = store; this.active = new Map(); this.maxWorkers = maxWorkers; this.stopTimeoutMs = stopTimeoutMs; this.sdkReady = sdkReady;
    this.recovering = new Map();this.mutating=new Set();this.forkSession=forkSession;
    for (const summary of store.list()) {const lease=store.control.readLease(summary.sessionId);if(lease)this.recovering.set(summary.sessionId,lease);}
    this.pluginEnvironment = pluginEnvironment;
    this.resourceHome = resourceHome;
    this.workerFactory = workerFactory ?? ((env) => fork(workerFile, [], { stdio: ['ignore','ignore','ignore','ipc'], env, detached: true, serialization: 'json' }));
  }
  isBusy() {
    for(const [sessionId,lease] of this.recovering)if(!processAlive(lease.pid)){this.store.control.clearLease(sessionId,lease.runId);this.recovering.delete(sessionId);}
    return this.active.size > 0 || this.recovering.size > 0 || this.mutating.size>0 || !!this.worktrees?.integrating.size || !!this.worktrees?.preparing.size;
  }
  start(params, operation='prompt', browser) {
    const snapshot = this.store.snapshot(params.sessionId);
    const recovery = ['continue','retry'].includes(operation);
    const recoverySeq = recovery ? params.recoverySeq : undefined;
    if (recovery && (!Number.isSafeInteger(recoverySeq) || recoverySeq < 0)) fail('INVALID_ARGUMENT','The recovery request is missing a valid chat position.');
    const requestId = text(params.requestId, '请求标识', 160), prompt = recovery ? '' : operation==='compact' ? (params.customInstructions===undefined?'':text(params.customInstructions,'整理要求',8000)) : ['integrate','revert'].includes(operation) ? operation : text(params.prompt, '消息', 128000), model = normalizeModel(params.model);
    if(['integrate','revert'].includes(operation)&&!snapshot.workspace)fail('WORKSPACE_MISSING','此会话没有独立 Worktree');
    const images=recovery||operation==='compact'?[]:imageReferences(params.images);
    const replaceEntryId = params.replaceEntryId === undefined ? undefined : text(params.replaceEntryId, '编辑消息位置', 160);
    if (replaceEntryId && operation !== 'prompt') fail('INVALID_ARGUMENT', '此操作不支持编辑消息');
    const hash = this.store.requestHash(prompt, model, operation,images,replaceEntryId,recoverySeq);
    const existing = this.store.existingRequest(snapshot.sessionId, requestId, hash);
    if (existing) return {accepted:true,runId:existing.runId,duplicate:true};
    if (recovery && (snapshot.latestSeq !== recoverySeq || !['failed','interrupted'].includes(snapshot.status))) fail('RECOVERY_CONFLICT','The chat has changed. Refresh it and try again.');
    readImageInputs(images,{metadataOnly:true});
    const credential = normalizeCredential(model, params.credential);
    const choice={...model,...(credential.accountId?{accountSubject:oauthAccountSubject(credential.accountId)}:{})};
    if(params.modelRevision!==undefined&&params.modelRevision!==(snapshot.modelRevision??0)||
      snapshot.model&&modelChoiceKey(snapshot.model)!==modelChoiceKey(choice))
      fail('MODEL_CONFLICT','The chat model changed on another device. Refresh and choose again.');
    if (!this.sdkReady()) fail('SDK_MISSING', '远端 Pi 运行依赖尚未安装完整，请重新准备远端组件');
    this.isBusy();
    if (snapshot.activeRunId || this.active.has(snapshot.sessionId) || this.recovering.has(snapshot.sessionId) || this.mutating.has(snapshot.sessionId) || this.worktrees?.integrating.has(snapshot.sessionId) || this.worktrees?.preparing.has(snapshot.sessionId)) fail('RUN_ACTIVE', '当前会话仍有运行任务');
    this.worktrees?.assertAvailable(snapshot.cwd,snapshot.sessionId);
    if (this.active.size + this.recovering.size >= this.maxWorkers) fail('CAPACITY_EXCEEDED', '远端并发任务已满，请稍后重试');
    if (replaceEntryId) {
      const latest = this.store.record(snapshot.sessionId).history.messages.filter(message => message.role === 'user').at(-1);
      if (!latest || latest.id !== replaceEntryId) fail('EDIT_CONFLICT', '只能编辑最后一条用户消息，请刷新后重试');
    }
    const env = { ...workerEnvironment(), ...this.pluginEnvironment(snapshot.sessionId) };
    const runId = this.store.begin(snapshot.sessionId, requestId, prompt, model, operation, images, replaceEntryId, recoverySeq, choice);
    let child;
    try { child = this.workerFactory(env); }
    catch { this.store.append(snapshot.sessionId,runId,'run.failed',{code:'WORKER_START_FAILED',message:'无法启动 Agent 执行进程'}); return {accepted:true,runId,duplicate:false}; }
    const running = { child, runId, operation, result:null, stopping:false, timer:null,controller:new AbortController(),promotions:new Map(),browser };
    this.active.set(snapshot.sessionId, running);
    child.on('message', message => this.handleWorker(snapshot.sessionId, running, message));
    child.on('error', () => {
      if(this.active.get(snapshot.sessionId)!==running)return;
      running.result={type:'run.failed',data:{code:'WORKER_START_FAILED',message:'Agent 执行进程启动失败'}};
      if(child.pid)this.kill(running);else this.finish(snapshot.sessionId,running,running.result);
    });
    child.on('exit', () => this.finish(snapshot.sessionId, running, running.result ?? {type:running.stopping?'run.stopped':'run.interrupted',data:running.stopping?{reason:'用户停止'}:{code:'WORKER_EXITED',message:'Agent 执行进程意外退出，请核对已执行的操作'}}));
    try{if(Number.isInteger(child.pid))this.store.control.writeLease(snapshot.sessionId,{pid:child.pid,runId});}
    catch{running.result={type:'run.failed',data:{code:'STATE_WRITE_FAILED',message:'无法保存执行进程记录，任务未开始'}};this.kill(running);return {accepted:true,runId,duplicate:false};}
    // Key is sent over private IPC only and is not retained in run state.
    try { child.send({type:'start',...(browser?{localBrowser:true}:{}),sessionId:snapshot.sessionId,runId,cwd:snapshot.cwd,historyCwd:snapshot.historyCwd,workspace:snapshot.workspace,sessionDir:this.store.directory(snapshot.sessionId),resourceHome:this.resourceHome,prompt,replaceEntryId,...(images.length?{images}:{}),operation,...(operation==='compact'?{customInstructions:prompt}:{}),model:choice,credential}, error => {
      if (error && this.active.get(snapshot.sessionId)===running) { running.result={type:'run.failed',data:{code:'WORKER_START_FAILED',message:'无法向执行进程发送任务'}}; this.kill(running); }
    }); } catch {
      // Acceptance is durable already. A failed IPC handoff must not look like a rejected request.
      running.result={type:'run.failed',data:{code:'WORKER_START_FAILED',message:'无法向执行进程发送任务'}};
      this.kill(running);
    }
    return {accepted:true,runId,duplicate:false};
  }
  lookup(params) {
    const record=this.store.record(params.sessionId);
    const requestId=text(params.requestId,'请求标识',160);
    const entry=record.requests.get(requestId);
    return entry?{accepted:true,runId:entry.runId,...(entry.kind?{kind:entry.kind}:{}),...(entry.kind==='queue'?{status:record.snapshot.queue?.find(item=>item.requestId===requestId)?.status??'settled'}:{})}:{accepted:false};
  }
  read(params) {
    const record=this.store.record(params.sessionId),requestId=text(params.requestId,'请求标识',160);
    const request=record.requests.get(requestId);
    if(!request)fail('RUN_NOT_FOUND','远端未找到该委派请求；不要自动重复发送');
    const runId=request.runId,run=record.runs.get(runId);
    const status=run?.status??'unknown';
    const durableOutput=record.history.runOutput(runId), nativeIds=new Set(record.history.messages.map(ref=>ref.id));
    const liveOutput=record.snapshot.messages.filter(message=>message.runId===runId&&message.role==='assistant'&&!nativeIds.has(message.piEntryId)).map(message=>message.text??'').filter(Boolean).join('\n\n');
    const output=[durableOutput,liveOutput].filter(Boolean).join('\n\n');
    const offset=params.offset??0,limit=params.limit??8000;
    if(!Number.isSafeInteger(offset)||offset<0||offset>output.length||!Number.isSafeInteger(limit)||limit<1||limit>16000)fail('INVALID_CURSOR','输出游标或长度无效');
    const nextOffset=Math.min(output.length,offset+limit);
    return {delegatedRun:{sessionId:params.sessionId,requestId,runId,status,updatedAt:run?.updatedAt??record.snapshot.updatedAt,
      output:output.slice(offset,nextOffset),nextOffset,hasMore:nextOffset<output.length,error:run?.error??'',
      activity:record.snapshot.activeRunId===runId?record.snapshot.activity?.type:'idle'}};
  }
  compact(params){return this.start(params,'compact');}
  enqueue(params){
    const snapshot=this.store.snapshot(params.sessionId);
    const runId=text(params.runId,'运行标识',160),requestId=text(params.requestId,'请求标识',160),prompt=text(params.prompt,'消息',32000);
    const mode=params.mode;if(!['steer','followUp'].includes(mode))fail('INVALID_ARGUMENT','队列方式无效');
    const images=imageReferences(params.images);
    const hash=createHash('sha256').update(JSON.stringify({runId,prompt,mode,...(images.length?{images}:{})})).digest('hex');
    const existing=this.store.existingRequest(snapshot.sessionId,requestId,hash);
    if(existing)return {accepted:true,runId:existing.runId,requestId,duplicate:true};
    readImageInputs(images,{metadataOnly:true});
    const running=this.active.get(snapshot.sessionId);
    if(!running||running.runId!==runId||running.stopping||running.result||running.integrating||!['prompt','continue','retry'].includes(running.operation))fail('RUN_CONFLICT','任务正在整理或合入，暂时不能加入新消息');
    const queue=snapshot.queue??[];if(queue.filter(item=>item.status==='queued').length>=20)fail('QUEUE_LIMIT','待执行消息已满，请等待或取消部分消息');
    const item={requestId,runId,mode,prompt,...(images.length?{images}:{}),status:'queued',messageId:'user-'+runId+'-'+createHash('sha256').update(requestId).digest('hex').slice(0,16)};
    this.store.append(snapshot.sessionId,runId,'session.queue',{queue:[...queue.filter(item=>item.status==='queued'),...queue.filter(item=>item.status!=='queued').slice(-30),item],request:{requestId,hash}});
    this.sendControl(snapshot.sessionId,running,{type:'enqueue',item});
    return {accepted:true,runId,requestId,duplicate:false};
  }
  cancelQueued(params){
    const snapshot=this.store.snapshot(params.sessionId),requestId=text(params.requestId,'请求标识',160),runId=text(params.runId,'运行标识',160);
    const item=snapshot.queue?.find(item=>item.requestId===requestId);
    if(!item)fail('QUEUE_NOT_FOUND','队列消息不存在');
    if(item.runId!==runId)fail('RUN_CONFLICT','运行任务已改变，请刷新');
    const running=this.active.get(snapshot.sessionId);
    if(item.status==='queued'&&running?.runId===runId&&!running.result)this.sendControl(snapshot.sessionId,running,{type:'queueCancel',requestId});
    return {requested:true,requestId};
  }
  async steerQueued(params){
    const snapshot=this.store.snapshot(params.sessionId),requestId=text(params.requestId,'Request ID',160),runId=text(params.runId,'Run ID',160);
    const item=snapshot.queue?.find(item=>item.requestId===requestId);
    if(!item||item.runId!==runId)fail('QUEUE_NOT_FOUND','The queued message no longer belongs to this run.');
    if(item.mode==='steer')return {steered:true,requestId};
    const running=this.active.get(snapshot.sessionId);
    if(item.status!=='queued'||!running||running.runId!==runId||running.stopping||running.result||running.integrating)
      fail('QUEUE_NOT_PENDING','The message can no longer be moved to steering.');
    const pending=running.promotions.get(requestId);
    if(pending)return pending.promise;
    let resolve,reject;
    const promise=new Promise((yes,no)=>{resolve=yes;reject=no;});
    const timer=setTimeout(()=>{
      running.promotions.delete(requestId);
      reject(new RemoteError('QUEUE_STEER_UNCONFIRMED','The worker did not confirm the change.'));
    },8000);
    timer.unref();
    running.promotions.set(requestId,{promise,resolve,reject,timer});
    this.sendControl(snapshot.sessionId,running,{type:'queueSteer',requestId});
    return promise;
  }
  confirmSteering(sessionId,running,requestId,moved){
    const queue=this.store.snapshot(sessionId).queue??[];
    const item=queue.find(item=>item.requestId===requestId&&item.runId===running.runId);
    if(moved&&item?.mode==='followUp'){
      item.mode='steer';
      this.store.append(sessionId,running.runId,'session.queue',{queue});
    }
    const pending=running.promotions.get(requestId);
    if(!pending)return;
    running.promotions.delete(requestId);clearTimeout(pending.timer);
    if(moved&&item)pending.resolve({steered:true,requestId});
    else pending.reject(new RemoteError('QUEUE_NOT_PENDING','The message can no longer be moved to steering.'));
  }
  dismissQueued(params){
    const snapshot=this.store.snapshot(params.sessionId),requestId=text(params.requestId,'请求标识',160),runId=text(params.runId,'运行标识',160);
    const item=snapshot.queue?.find(item=>item.requestId===requestId);
    if(!item)return {removed:true,requestId};
    if(item.runId!==runId)fail('RUN_CONFLICT','队列消息所属任务已改变，请刷新');
    if(!['failed','interrupted'].includes(item.status))fail('RUN_CONFLICT','消息尚未结束，不能移除');
    // Acknowledgement only: do not cancel, replay, or alter either run's history.
    this.store.append(snapshot.sessionId,item.runId,'session.queue',{queue:snapshot.queue.filter(entry=>entry.requestId!==requestId)});
    return {removed:true,requestId};
  }
  sendControl(sessionId,running,message){
    const failed=()=>{if(this.active.get(sessionId)!==running||running.result)return;running.result={type:'run.interrupted',data:{code:'WORKER_IPC_FAILED',message:'执行进程通信中断，队列消息是否执行请先核对'}};this.kill(running);};
    try{running.child.send(message,error=>{if(error)failed();});}catch{failed();}
  }
  updateQueue(sessionId,running,requestId,status,error){
    if(!['delivered','cancelled','failed'].includes(status))return;
    const queue=this.store.snapshot(sessionId).queue??[],item=queue.find(item=>item.requestId===requestId&&item.runId===running.runId);
    if(!item||item.status!=='queued')return;
    item.status=status;if(error)item.error=String(error).slice(0,1000);
    this.store.append(sessionId,running.runId,'session.queue',{queue});
  }
  deleteSession(params) {
    const directory = this.store.directory(params.sessionId); this.isBusy();
    const lease = this.store.control.readLease(params.sessionId);
    if (lease && processAlive(lease.pid)) fail('RUN_ACTIVE', '此会话的执行进程尚未退出');
    if (this.active.has(params.sessionId) || this.recovering.has(params.sessionId) || this.mutating.has(params.sessionId) || this.worktrees?.preparing.has(params.sessionId))
      fail('RUN_ACTIVE', '此会话仍在执行或创建分支，请结束后再删除');
    this.store.validateDeletion(params);
    if(this.worktrees&&(this.store.sessions.get(params.sessionId)?.snapshot.workspace||this.store.sessions.get(params.sessionId)?.snapshot.retainedWorkspace)){
      this.mutating.add(params.sessionId);
      return this.worktrees.remove(params.sessionId).then(()=>this.store.deleteSession(params)).finally(()=>this.mutating.delete(params.sessionId));
    }
    return this.store.deleteSession(params);
  }
  async forkSessionAt(params){
    const source=this.store.record(params.sourceSessionId).snapshot;const target=params.targetSessionId;this.store.directory(target);
    if(source.workspace)fail('WORKSPACE_FORK','独立工作区的历史分支请在新会话中创建，避免两个会话共用同一 Worktree');
    const messageId=text(params.messageId,'消息标识',240);
    const existing=this.store.sessions.get(target)?.snapshot;
    if(existing){if(existing.fork?.sourceSessionId===source.sessionId&&existing.fork?.messageId===messageId)return {snapshot:this.store.snapshot(target),draft:existing.fork.draft,duplicate:true};fail('SESSION_CONFLICT','目标会话已存在');}
    if(this.mutating.has(source.sessionId)||this.mutating.has(target)||this.worktrees?.preparing.has(source.sessionId))
      fail('RUN_ACTIVE','会话仍在处理中');
    // Exclude deletion, workspace changes and new run admissions only. The
    // existing worker stays subscribed and owns its stream and queue.
    this.mutating.add(source.sessionId);this.mutating.add(target);
    const stage=this.store.directory(target)+'.fork-'+randomUUID();
    try{
      const {draft}=await this.forkSession({sourceDir:this.store.directory(source.sessionId),targetDir:stage,
        cwd:source.cwd,historyCwd:source.historyCwd,entryId:messageId.replace(/^pi-/,'')});
      const fork={sourceSessionId:source.sessionId,messageId,draft};
      const snapshot=this.store.commitFork(stage,{sessionId:target,cwd:source.cwd,model:source.model,projectId:typeof params.projectId==='string'?params.projectId:source.projectId,title:typeof params.title==='string'?params.title:source.title+' · 分支'},fork);
      return {snapshot,draft,duplicate:false};
    }finally{this.mutating.delete(source.sessionId);this.mutating.delete(target);fs.rmSync(stage,{recursive:true,force:true});}
  }
  handleWorker(sessionId, running, message) {
    if (this.active.get(sessionId)!==running || !message || running.result) return;
    try {
      if(message.type==='integration.ready'&&this.worktrees&&!running.integrating){
        running.integrating=true;
        const receipt=running.operation==='integrate'?this.worktrees.state(sessionId)?.receipt:message.receipt;
        void this.worktrees.integrate(sessionId,running.runId,receipt,{signal:running.controller.signal,
          force:['integrate','revert'].includes(running.operation),action:running.operation==='revert'?'revert':'integrate',
          repair:prompt=>new Promise((resolve,reject)=>{
            const id=randomUUID();running.repair={id,resolve,reject};this.sendControl(sessionId,running,{type:'integration.repair',id,prompt});
          })
        }).catch(()=>{}).finally(()=>{
          running.repair?.reject(new Error('Integration ended'));running.repair=undefined;
          if(this.active.get(sessionId)===running&&!running.stopping)this.sendControl(sessionId,running,{type:'integration.result'});
        });
      }else if(message.type==='integration.repaired'&&running.repair?.id===message.id){
        const pending=running.repair;running.repair=undefined;
        if(message.error)pending.reject(new Error(message.error));else pending.resolve(message.receipt);
      }else if(message.type==='browser.call'&&running.browser&&!running.stopping){
        const reply=(fields)=>{
          if(this.active.get(sessionId)===running&&!running.stopping&&!running.result)
            this.sendControl(sessionId,running,{type:'browser.result',id:message.id,...fields});
        };
        void running.browser(message.args,running.controller.signal).then(result=>reply({result}),error=>reply({error:String(error.message).slice(0,240)}));
      }else if (message.type === 'event') {
        if (!['message.delta','message.completed','message.user','message.context','tool.started','tool.output','tool.completed','artifact.presented','session.activity','session.usage'].includes(message.eventType)) return;
        this.store.append(sessionId,running.runId,message.eventType,message.data);
      } else if(message.type==='replaced'||message.type==='history'){
        const page=this.store.snapshot(sessionId);
        this.store.append(sessionId,running.runId,'session.history',{messages:page.messages,history:page.history});
      } else if(message.type==='queue'){
        this.updateQueue(sessionId,running,message.requestId,message.status,message.error);
      } else if(message.type==='queueSteered'){
        this.confirmSteering(sessionId,running,message.requestId,message.moved===true);
      } else if (message.type === 'end') {
        running.result = running.stopping ? {type:'run.stopped',data:{reason:'用户停止'}}
          : message.error ? {type:'run.failed',data:message.error} : {type:'run.completed',data:{}};
      }
    } catch (error) {
      const data=error instanceof RemoteError
        ? {code:error.code,message:error.message}
        : {code:'STATE_WRITE_FAILED',message:'无法保存执行状态，任务已停止'};
      running.result={type:'run.failed',data};
      this.kill(running);
    }
  }
  finish(sessionId, running, result) {
    if (this.active.get(sessionId)!==running) return;
    if (running.timer) clearTimeout(running.timer);
    running.controller.abort();running.repair?.reject(new Error('Worker ended'));running.repair=undefined;
    for(const pending of running.promotions.values()){
      clearTimeout(pending.timer);pending.reject(new RemoteError('QUEUE_STEER_UNCONFIRMED','The run ended before the worker confirmed the change.'));
    }
    running.promotions.clear();
    this.store.control.clearLease(sessionId,running.runId);
    this.active.delete(sessionId);
    this.store.append(sessionId,running.runId,result.type,result.data);
    const workspace=this.worktrees?.state(sessionId);
    if(workspace && ['working','verifying','queued','merging','repairing'].includes(workspace.state))
      this.worktrees.update(sessionId,running.runId,{state:'attention',message:'运行已结束，未合入改动仍保留在 Worktree'});
  }
  kill(running) {
    // A detached worker has its own process group; do not signal unrelated processes.
    try { if (running.child.pid) process.kill(-running.child.pid,'SIGKILL'); else running.child.kill('SIGKILL'); }
    catch { try { running.child.kill('SIGKILL'); } catch {} }
  }
  stop(params) {
    const snapshot = this.store.snapshot(params.sessionId);
    const runId = text(params.runId, '运行标识', 160);
    const running = this.active.get(snapshot.sessionId);
    if (!running) { if ([...this.store.record(snapshot.sessionId).requests.values()].some(r=>r.runId===runId)) return {requested:true,runId}; fail('RUN_NOT_FOUND','运行任务不存在'); }
    if (running.runId!==runId) fail('RUN_CONFLICT','运行任务已改变，请刷新');
    if (!running.stopping) {
      running.stopping=true;
      running.controller.abort();running.repair?.reject(new Error('Stopped'));running.repair=undefined;
      running.child.send({type:'stop'},()=>{});
      running.timer=setTimeout(()=>this.kill(running),this.stopTimeoutMs); running.timer.unref?.();
    }
    return {requested:true,runId};
  }
  async shutdown() {
    for (const [sessionId,running] of this.active) this.stop({sessionId,runId:running.runId});
    await new Promise(resolve=>{ const timer=setInterval(()=>{if(!this.active.size){clearInterval(timer);resolve();}},25); if(!this.active.size){clearInterval(timer);resolve();} });
  }
}
