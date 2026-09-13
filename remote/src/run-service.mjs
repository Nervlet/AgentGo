import { fork } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {sdkAvailable} from './dependencies.mjs';
export {sdkAvailable};
import { fail, text } from './errors.mjs';
import { normalizeModel, apiKeyFrom } from './model.mjs';
import { workerEnvironment } from './environment.mjs';
import {readLease,writeLease,clearLease,processAlive} from './worker-leases.mjs';
const workerFile = fileURLToPath(new URL('./worker.mjs', import.meta.url));
export class RunService {
  constructor(store, { workerFactory, maxWorkers = 3, stopTimeoutMs = 5000, sdkReady = sdkAvailable } = {}) {
    this.store = store; this.active = new Map(); this.maxWorkers = maxWorkers; this.stopTimeoutMs = stopTimeoutMs; this.sdkReady = sdkReady;
    this.recovering = new Map();
    for (const summary of store.list()) {const lease=readLease(store.directory(summary.sessionId));if(lease)this.recovering.set(summary.sessionId,{...lease,cwd:summary.cwd});}
    this.workerFactory = workerFactory ?? (() => fork(workerFile, [], { stdio: ['ignore','ignore','ignore','ipc'], env: workerEnvironment(), detached: true, serialization: 'json' }));
  }
  isBusy() {
    for(const [sessionId,lease] of this.recovering)if(!processAlive(lease.pid)){clearLease(this.store.directory(sessionId),lease.runId);this.recovering.delete(sessionId);}
    return this.active.size > 0 || this.recovering.size > 0;
  }
  start(params) {
    const snapshot = this.store.snapshot(params.sessionId);
    const requestId = text(params.requestId, '请求标识', 160), prompt = text(params.prompt, '消息', 128000), model = normalizeModel(params.model);
    const hash = this.store.requestHash(prompt, model);
    const existing = this.store.existingRequest(snapshot.sessionId, requestId, hash);
    if (existing) return {accepted:true,runId:existing.runId,duplicate:true};
    const apiKey = apiKeyFrom(params.credential);
    if (!this.sdkReady()) fail('SDK_MISSING', '远端 Pi 运行依赖尚未安装完整，请重新准备远端组件');
    if (snapshot.activeRunId || this.active.has(snapshot.sessionId)) fail('RUN_ACTIVE', '当前会话仍有运行任务');
    if (this.active.size >= this.maxWorkers) fail('CAPACITY_EXCEEDED', '远端并发任务已满，请稍后重试');
    this.isBusy();
    for (const running of [...this.active.values(),...this.recovering.values()]) {
      const relative = path.relative(running.cwd, snapshot.cwd);
      const reverse = path.relative(snapshot.cwd, running.cwd);
      const contains = p => p === '' || (!p.startsWith('..' + path.sep) && p !== '..' && !path.isAbsolute(p));
      if (contains(relative) || contains(reverse)) fail('WORKSPACE_BUSY', '此目录或其上下级目录正在被另一个任务使用');
    }
    const record = this.store.record(snapshot.sessionId);
    if (record.events.length >= 100000) fail('STATE_LIMIT', '此会话记录较多，请新建会话');
    const runId = this.store.begin(snapshot.sessionId, requestId, prompt, model);
    let child;
    try { child = this.workerFactory(); }
    catch { this.store.append(snapshot.sessionId,runId,'run.failed',{code:'WORKER_START_FAILED',message:'无法启动 Agent 执行进程'}); return {accepted:true,runId,duplicate:false}; }
    const running = { child, runId, cwd:snapshot.cwd, result:null, stopping:false, timer:null };
    this.active.set(snapshot.sessionId, running);
    child.on('message', message => this.handleWorker(snapshot.sessionId, running, message));
    child.on('error', () => {
      if(this.active.get(snapshot.sessionId)!==running)return;
      running.result={type:'run.failed',data:{code:'WORKER_START_FAILED',message:'Agent 执行进程启动失败'}};
      if(child.pid)this.kill(running);else this.finish(snapshot.sessionId,running,running.result);
    });
    child.on('exit', () => this.finish(snapshot.sessionId, running, running.result ?? {type:running.stopping?'run.stopped':'run.interrupted',data:running.stopping?{reason:'用户停止'}:{code:'WORKER_EXITED',message:'Agent 执行进程意外退出，请核对已执行的操作'}}));
    try{if(Number.isInteger(child.pid))writeLease(this.store.directory(snapshot.sessionId),{pid:child.pid,runId});}
    catch{running.result={type:'run.failed',data:{code:'STATE_WRITE_FAILED',message:'无法保存执行进程记录，任务未开始'}};this.kill(running);return {accepted:true,runId,duplicate:false};}
    // Key is sent over private IPC only and is not retained in run state.
    try { child.send({type:'start',sessionId:snapshot.sessionId,runId,cwd:snapshot.cwd,sessionDir:this.store.directory(snapshot.sessionId),prompt,model,credential:{apiKey}}, error => {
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
    return entry?{accepted:true,runId:entry.runId}:{accepted:false};
  }
  handleWorker(sessionId, running, message) {
    if (this.active.get(sessionId)!==running || !message || running.result) return;
    try {
      if (message.type === 'event') {
        if (!['message.delta','message.completed','tool.started','tool.output','tool.completed'].includes(message.eventType)) return;
        this.store.append(sessionId,running.runId,message.eventType,message.data);
      } else if (message.type === 'approval') {
        if (running.stopping) { running.child.send({type:'approval',approvalId:message.approvalId,decision:'cancel'}); return; }
        this.store.append(sessionId,running.runId,'approval.requested',{approvalId:message.approvalId,toolCallId:message.toolCallId,toolName:message.toolName,input:message.input,createdAt:new Date().toISOString()});
      } else if (message.type === 'end') {
        running.result = running.stopping ? {type:'run.stopped',data:{reason:'用户停止'}}
          : message.error ? {type:'run.failed',data:message.error} : {type:'run.completed',data:{}};
      }
    } catch {
      running.result={type:'run.failed',data:{code:'STATE_WRITE_FAILED',message:'无法保存执行状态，任务已停止'}};
      this.kill(running);
    }
  }
  finish(sessionId, running, result) {
    if (this.active.get(sessionId)!==running) return;
    if (running.timer) clearTimeout(running.timer);
    clearLease(this.store.directory(sessionId),running.runId);
    this.active.delete(sessionId);
    this.store.append(sessionId,running.runId,result.type,result.data);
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
      for (const approval of snapshot.approvals) this.store.append(snapshot.sessionId,runId,'approval.resolved',{approvalId:approval.approvalId,decision:'cancel'});
      running.child.send({type:'stop'},()=>{});
      running.timer=setTimeout(()=>this.kill(running),this.stopTimeoutMs); running.timer.unref?.();
    }
    return {requested:true,runId};
  }
  approve(params) {
    const snapshot = this.store.snapshot(params.sessionId), record = this.store.record(params.sessionId);
    const approvalId=text(params.approvalId,'审批标识',160), runId=text(params.runId,'运行标识',160);
    if (!['allow','deny'].includes(params.decision)) fail('INVALID_ARGUMENT','审批决定无效');
    const previous=record.decisions.get(approvalId);
    if (previous) {
      if (previous.runId!==runId || previous.decision!==params.decision) fail('APPROVAL_CONFLICT','此审批已有不同决定');
      return {accepted:true,duplicate:true};
    }
    const running=this.active.get(snapshot.sessionId);
    if (!running || running.stopping || running.runId!==runId) fail('APPROVAL_EXPIRED','此操作已结束，审批不再有效');
    if (!snapshot.approvals.some(a=>a.approvalId===approvalId&&a.runId===runId)) fail('APPROVAL_EXPIRED','此审批已失效');
    this.store.append(snapshot.sessionId,runId,'approval.resolved',{approvalId,decision:params.decision});
    running.child.send({type:'approval',approvalId,decision:params.decision},()=>{});
    return {accepted:true,duplicate:false};
  }
  async shutdown() {
    for (const [sessionId,running] of this.active) this.stop({sessionId,runId:running.runId});
    await new Promise(resolve=>{ const timer=setInterval(()=>{if(!this.active.size){clearInterval(timer);resolve();}},25); if(!this.active.size){clearInterval(timer);resolve();} });
  }
}
