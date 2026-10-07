import { util } from '@kit.ArkTS';
import { AppToolArgs } from '../agent/local/LocalAgentProtocol';
import { AgentParams, AgentResult } from '../agent/AgentProtocol';
import { AgentView } from '../agent/AgentRuntime';
import { AgentRemoteError } from '../agent/AgentRpcClient';
import { HostProfile } from '../ssh/HostProfile';
import { PersistedWorkbench, ProjectProfile, TaskSession, bindProjectLocation, newProject, isGlobalTask } from '../workspace/WorkbenchModels';
import { copyTaskSession } from '../workspace/WorkbenchManagement';
import { sessionDeletionPending } from '../workspace/SessionDeletion';
import { projectAgentConversation } from '../workspace/AgentConversationProjection';
import { ApplicationJob, ApplicationJobOutput, ApplicationJobStore, ApplicationJobOperations, terminalApplicationJob } from './ApplicationJobModels';
export interface JobRemote { request(host: HostProfile, method: string, params: AgentParams): Promise<AgentResult>; }
export interface JobAgent { sync(task: TaskSession, host: HostProfile): Promise<void>; delegate(task: TaskSession, host: HostProfile, requestId: string, onSubmit: () => void): Promise<string>; }
export interface JobContext { saveProject: (project: ProjectProfile) => Promise<void>; createSession: (projectId: string, title: string | undefined, sessionId: string) => Promise<TaskSession>; requireMembership?: () => void; activity?: (id: string, active: boolean) => void; completed?: (hostId: string) => void; snapshot: () => PersistedWorkbench; commit: (base: PersistedWorkbench, state: PersistedWorkbench) => Promise<void>; }
interface VerifiedProject { projectId: string; }
interface JobPage { offset: number; value: ApplicationJobOutput; }
function targetKey(host: HostProfile): string { return JSON.stringify([host.hostname,host.port,host.username]); }
function message(error: Error): string { return (error.message || '操作未完成').slice(0,1000); }

/** Application-owned coordination: no page state, no terminal reuse, no automatic replay of mutations. */
export class ApplicationJobService implements ApplicationJobOperations {
  private jobs: Map<string, ApplicationJob> = new Map<string, ApplicationJob>();
  private launching: Set<string> = new Set<string>();
  private reads: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private pages: Map<string, JobPage> = new Map<string, JobPage>();
  private projectionTimers: Map<string, number> = new Map<string, number>();
  private projectionViews: Map<string, AgentView> = new Map<string, AgentView>();
  private projectQueue: Promise<void> = Promise.resolve();
  private closed: boolean = false;
  private activeExecution: boolean = true;
  private pollTimer: number = -1;
  private context: JobContext;
  private storage: ApplicationJobStore;
  private remote: JobRemote;
  private agent: JobAgent;
  constructor(context: JobContext, storage: ApplicationJobStore, remote: JobRemote, agent: JobAgent) {
    this.context=context;this.storage=storage;this.remote=remote;this.agent=agent;
    storage.load().forEach((job: ApplicationJob): void => {
      if(!terminalApplicationJob(job.status)){job.status=job.sent?'unknown':job.args?'queued':'interrupted';job.error=job.sent?'正在确认远端结果；不会重复提交':job.args?'任务已保留，返回前台后继续提交':'任务尚未发送，App 已中断；没有自动重试';}
      this.jobs.set(job.id,job);
    });
  }
  setActive(active: boolean): void {
    this.activeExecution=active;
    if(this.pollTimer!==-1)clearTimeout(this.pollTimer);this.pollTimer=-1;
    if(active&&!this.closed)this.reconcile();
  }
  private reconcile(): void {
    if(this.closed||!this.activeExecution)return;
    for(const job of this.list().reverse()) {
      if(!job.sent&&job.args&&!terminalApplicationJob(job.status))this.schedule(job);
      else if(job.sent&&!terminalApplicationJob(job.status))this.refreshBounded(job,0,1,0).catch(()=>{});
    }
    if(this.list().some((job: ApplicationJob)=>!terminalApplicationJob(job.status)))this.pollTimer=setTimeout(()=>{this.pollTimer=-1;this.reconcile();},3000);
  }
  private schedule(job: ApplicationJob): void {
    if(!this.activeExecution||this.closed||this.launching.has(job.id)||job.sent||!job.args||terminalApplicationJob(job.status))return;
    // Submit to a given target in order. A busy remote run is polled, never interrupted.
    if(job.sessionId&&this.list().some((other: ApplicationJob)=>other.id!==job.id&&other.sessionId===job.sessionId&&
      !other.sent&&!terminalApplicationJob(other.status)&&(this.launching.has(other.id)||other.createdAt<job.createdAt||(other.createdAt===job.createdAt&&(other.queueOrder??0)<(job.queueOrder??0)))))return;
    this.launching.add(job.id);job.status='preparing';job.error='';this.save(job);this.context.activity?.(job.id,true);
    this.launch(job,job.args).catch((error: Error): void=>{
      const busy=error instanceof AgentRemoteError&&(error as AgentRemoteError).code==='RUN_ACTIVE';
      if(job.cancelRequested&&!job.sent){job.status='cancelled';job.args=undefined;job.error='';}
      else if((busy&&job.args?.delivery==='queue')||(!this.activeExecution&&!job.sent)){
        job.sent=false;job.status='queued';job.error=busy?'目标会话正在执行，消息已排队':'等待返回前台继续提交';
      }else{job.status=job.sent&&!(error instanceof AgentRemoteError)?'unknown':'failed';job.error=message(error);}
      this.save(job);
    }).finally(()=>{
      this.launching.delete(job.id);this.context.activity?.(job.id,false);
      if(this.activeExecution&&this.pollTimer===-1&&!this.closed)this.pollTimer=setTimeout(()=>{this.pollTimer=-1;this.reconcile();},3000);
    }).catch(()=>{});
  }
  list(): ApplicationJob[] { return Array.from(this.jobs.values()).sort((left: ApplicationJob,right: ApplicationJob):number=>right.createdAt.localeCompare(left.createdAt)||(right.queueOrder??0)-(left.queueOrder??0)); }
  private save(job: ApplicationJob): void { job.updatedAt=new Date().toISOString(); this.storage.save(job); }
  private host(hostId: string, job?: ApplicationJob): HostProfile {
    const host=this.context.snapshot().hosts.find((value: HostProfile): boolean => value.id===hostId&&!value.removed);
    if(!host||!host.credentialId)throw new Error('机器不存在或缺少 SSH 凭据，请先配置连接');
    if(job&&targetKey(host)!==job.targetKey)throw new Error('该机器的连接地址已改变，请恢复原地址后查询任务');
    return host;
  }
  private task(sessionId: string): TaskSession {
    if(sessionDeletionPending(sessionId, this.context.snapshot().tasks.find((task: TaskSession) => task.id === sessionId)))throw new Error('目标会话正在删除');
    const state=this.context.snapshot();
    const task=state.tasks.find((value: TaskSession): boolean => value.id===sessionId);
    if(!task||isGlobalTask(task)||task.archived||!state.projects.some((p: ProjectProfile): boolean => p.id===task.projectId))throw new Error('请选择未归档的远程项目会话');
    if(task.forkDraft||(task.forkOrigin&&!task.forkOrigin.contextReady))throw new Error('目标会话有未完成的分叉，请先处理');
    return task;
  }
  private get(id: string): ApplicationJob { const job=this.jobs.get(id);if(!job)throw new Error('任务记录不存在或无法读取，请先用 find_targets 查询 jobs；不要自动重复提交');return job; }
  private summary(job: ApplicationJob): string {
    return JSON.stringify({jobId:job.id,kind:job.kind,hostId:job.hostId,projectId:job.projectId,sessionId:job.sessionId,runId:job.runId,
      status:job.status,sourceSessionId:job.sourceId,createdAt:job.createdAt,updatedAt:job.updatedAt,error:job.error,
      received:true,accepted:job.accepted===true,cancelRequested:job.cancelRequested,message:job.status==='queued'?'消息已排队，尚未发送；使用 read_job 或 wait_jobs 查询':job.status==='preparing'?'正在准备远端环境，请使用 wait_jobs 等待':undefined});
  }
  async execute(name: string,args: AppToolArgs,sourceId: string,operationId: string): Promise<string> {
    if(this.closed)throw new Error('应用任务服务已关闭');
    if(name==='remote_exec'||name==='delegate_session'||name==='send_message'){
      const submitted=JSON.parse(JSON.stringify(args)) as AppToolArgs;submitted.delivery=args.delivery??(name==='send_message'?'queue':'reject');
      return this.start(name==='send_message'?'delegate_session':name,submitted,sourceId,operationId);
    }
    if(name==='read_job')return this.read(args.jobId!,args.offset??0,args.limit??8000);
    if(name==='cancel_job'){const job=this.get(args.jobId!);job.cancelRequested=true;this.save(job);await this.cancel(job);return this.summary(job);}
    if(name==='wait_jobs') {
      const ids=args.jobIds!;ids.forEach((id: string): void => {this.get(id);});
      const deadline=Date.now()+(args.timeoutSeconds??10)*1000;
      do {
        await Promise.all(ids.map((id: string): Promise<void> => this.refreshBounded(this.get(id),0,1,Math.max(0,Math.min(1000,deadline-Date.now())))));
        if(ids.some((id: string): boolean => terminalApplicationJob(this.get(id).status))||Date.now()>=deadline||this.closed)break;
        await new Promise<void>((resolve)=>setTimeout(resolve,Math.min(1000,Math.max(0,deadline-Date.now()))));
      } while(Date.now()<deadline);
      return '['+ids.map((id: string): string => this.summary(this.get(id))).join(',')+']';
    }
    throw new Error('不支持的任务操作');
  }
  private start(name: string,args: AppToolArgs,sourceId: string,operationId: string): string {
    if(!operationId)throw new Error('缺少幂等操作标识');
    if(name==='remote_exec'&&!args.command?.trim())throw new Error('命令不能为空');
    if(name==='delegate_session'&&!args.prompt?.trim())throw new Error('委派任务内容不能为空');
    if(args.title!==undefined&&!args.title.trim())throw new Error('会话名称不能为空');
    if(args.directory!==undefined&&!args.directory.startsWith('/'))throw new Error('请使用绝对工作目录');
    const previous=Array.from(this.jobs.values()).find((job: ApplicationJob): boolean => job.sourceId===sourceId&&job.operationId===operationId);
    if(previous)return this.summary(previous);
    this.context.requireMembership?.();
    let hostId=args.hostId??'';
    if(name==='delegate_session') {
      if(args.sessionId){if(args.projectId||args.hostId||args.directory||args.title)throw new Error('已有会话只传 sessionId 和 prompt');hostId=this.task(args.sessionId).hostId;}
      else if(args.projectId){if(args.hostId||args.directory)throw new Error('projectId 不可与 hostId/directory 同时使用');const p=this.context.snapshot().projects.find((p: ProjectProfile): boolean=>p.id===args.projectId);hostId=p?.locations.find(l=>!l.retired)?.hostId??'';}
      else if(!args.hostId||!args.directory)throw new Error('新会话需要 projectId 或 hostId + directory');
    }
    const host=this.host(hostId);const now=new Date().toISOString();
    const job: ApplicationJob={id:'job-'+util.generateRandomUUID(),kind:name==='remote_exec'?'command':'delegate',sourceId,operationId,hostId,
      targetKey:targetKey(host),args:JSON.parse(JSON.stringify(args)) as AppToolArgs,accepted:false,queueOrder:this.list().reduce((max:number,value:ApplicationJob):number=>Math.max(max,value.queueOrder??0),0)+1,sessionId:args.sessionId,projectId:args.projectId,status:'queued',sent:false,cancelRequested:false,createdAt:now,updatedAt:now,error:''};
    this.save(job);this.jobs.set(job.id,job);this.schedule(job);
    return this.summary(job);
  }
  private active(job: ApplicationJob): boolean {
    if(this.closed)throw new Error('应用任务服务已关闭');
    if(job.cancelRequested){job.status='cancelled';job.args=undefined;this.save(job);return false;}
    if(!this.activeExecution){job.status='queued';job.error='等待返回前台继续提交';this.save(job);return false;}
    this.host(job.hostId,job);return true;
  }
  private async launch(job: ApplicationJob,args: AppToolArgs): Promise<void> {
    let host=this.host(job.hostId,job);
    // Prepare connection before sending side effects so cancellation during an upload remains effective.
    await this.remote.request(host,'hello',{protocolVersion:3});if(!this.active(job))return;
    if(job.kind==='command') {
      job.sent=true;this.save(job);
      const result=await this.remote.request(host,'command.start',{jobId:job.id,cwd:args.directory,command:args.command,timeoutSeconds:args.timeoutSeconds,sourceSessionId:job.sourceId});
      if(!result.commandJob)throw new Error('远端未返回命令状态');job.accepted=true;job.args=undefined;this.apply(job,result.commandJob);
    } else {
      // Reserve and persist the target ID before creating it. A restart may resume
      // that same missing draft, but never manufacture a second target for this job.
      if(!args.sessionId && (!job.sessionId || !this.context.snapshot().tasks.some((task: TaskSession): boolean => task.id === job.sessionId))) {
        if(!job.projectId){const project=JSON.parse(await this.verifyProject(job.hostId,args.directory!,args.directory!.split('/').filter((part: string): boolean=>!!part).pop()?.slice(0,80)||'项目')) as VerifiedProject;job.projectId=project.projectId;this.save(job);}
        if(!this.active(job))return;
        const state=this.context.snapshot();
        const project=state.projects.find((p: ProjectProfile): boolean=>p.id===job.projectId);
        const location=project?.locations.find(l=>!l.retired&&l.hostId===job.hostId);
        if(!project||!location)throw new Error('项目不可用');
        await this.remote.request(host,'directory.verify',{cwd:location.directory});if(!this.active(job))return;
        const latestProject=this.context.snapshot().projects.find((item: ProjectProfile):boolean=>item.id===project.id);
        if(!latestProject?.locations.some(item=>!item.retired&&item.id===location.id&&item.hostId===host.id&&item.directory===location.directory))throw new Error('验证期间项目位置已变化，请重新选择');
        if(!job.sessionId){job.sessionId='task-'+util.generateRandomUUID();this.save(job);}
        const created=await this.context.createSession(project.id,args.title,job.sessionId);
        if(created.id!==job.sessionId || created.projectId!==project.id || created.hostId!==job.hostId || created.directory!==location.directory)
          throw new Error('会话环境已变化，委派未发送');
      }
      if(!this.active(job))return;
      const task=copyTaskSession(this.task(job.sessionId!));host=this.host(task.hostId,job);
      task.draft=args.prompt!;task.attachments=[];task.forkDraft=undefined;
      job.runId=await this.agent.delegate(task,host,job.id,()=>{if(!this.active(job))throw new Error('任务已暂停或取消');job.sent=true;this.save(job);});job.status='running';job.accepted=true;job.args=undefined;job.error='';this.save(job);
    }
    if(job.cancelRequested)await this.cancel(job);
  }
  private apply(job: ApplicationJob,value: ApplicationJobOutput): void {
    if(!['queued','preparing','running','cancel_requested','completed','failed','cancelled','interrupted','unknown'].includes(value.status)||
      typeof value.output!=='string'||value.output.length>16000||!Number.isSafeInteger(value.nextOffset)||value.nextOffset<0||
      typeof value.hasMore!=='boolean'||(value.runId!==undefined&&(typeof value.runId!=='string'||!value.runId||value.runId.length>160))||
      (job.kind==='command'&&value.jobId!==undefined&&value.jobId!==job.id)||
      (job.kind==='delegate'&&value.sessionId!==undefined&&value.sessionId!==job.sessionId)||
      (job.runId&&value.runId&&job.runId!==value.runId))throw new Error('远端任务状态或标识无效');
    const wasTerminal=terminalApplicationJob(job.status);
    job.status=value.status;job.error=value.error??'';if(value.runId)job.runId=value.runId;job.accepted=true;job.args=undefined;
    if(job.cancelRequested&&(job.status==='running'||job.status==='preparing'))job.status='cancel_requested';this.save(job);
    if(!wasTerminal&&terminalApplicationJob(job.status))this.context.completed?.(job.hostId);
  }
  private async refresh(job: ApplicationJob,offset: number,limit: number): Promise<void> {
    try {
      const host=this.host(job.hostId,job);
      if(job.kind==='delegate'){const task=this.context.snapshot().tasks.find((task: TaskSession):boolean=>task.id===job.sessionId);if(task&&!sessionDeletionPending(task.id))this.agent.sync(task,host).catch(()=>{});}
      const result=await this.remote.request(host,job.kind==='command'?'command.read':'run.read',job.kind==='command'?
        {jobId:job.id,offset,limit}:{sessionId:job.sessionId,requestId:job.id,offset,limit});
      const value=job.kind==='command'?result.commandJob:result.delegatedRun;
      if(!value)throw new Error('远端任务状态无效');this.apply(job,value);this.pages.set(job.id,{offset,value});
      if(job.cancelRequested&&!terminalApplicationJob(job.status))await this.cancel(job);
    } catch(error) {
      if(error instanceof AgentRemoteError&&(error as AgentRemoteError).code==='INVALID_CURSOR')throw error as Error;
      // A lost connection is never reported as success or as a stopped remote process.
      if(!terminalApplicationJob(job.status))job.status='unknown';job.error=message(error as Error);this.save(job);
    }
  }
  private async refreshBounded(job: ApplicationJob,offset: number,limit: number,waitMs: number): Promise<void> {
    if(!this.activeExecution||this.launching.has(job.id)||!job.sent)return;
    let pending=this.reads.get(job.id);
    if(!pending){pending=this.refresh(job,offset,limit);this.reads.set(job.id,pending);const current=pending;pending.finally(()=>{if(this.reads.get(job.id)===current)this.reads.delete(job.id);}).catch(()=>{});}
    let timer=-1;
    try {await Promise.race<void>([pending,new Promise<void>(resolve=>{timer=setTimeout(resolve,waitMs);})]);}
    finally {if(timer!==-1)clearTimeout(timer);}
  }
  private async read(id: string,offset: number,limit: number): Promise<string> {
    const job=this.get(id);await this.refreshBounded(job,offset,limit,5000);
    const page=this.pages.get(id);const value=page?.offset===offset?page.value:undefined;
    return JSON.stringify({jobId:job.id,kind:job.kind,hostId:job.hostId,projectId:job.projectId,sessionId:job.sessionId,runId:job.runId,
      status:job.status,error:job.error,updatedAt:job.updatedAt,refreshing:this.reads.has(id)||this.launching.has(id),
      output:value?.output??'',nextOffset:value?.nextOffset??offset,hasMore:value?.hasMore??false,truncated:value?.truncated,
      exitCode:value?.exitCode,signal:value?.signal,activity:value?.activity,cancelRequested:job.cancelRequested});
  }
  private async cancel(job: ApplicationJob): Promise<void> {
    if(terminalApplicationJob(job.status))return;
    if(!job.sent){if(!this.launching.has(job.id)){job.status='cancelled';job.args=undefined;this.save(job);}return;}
    const host=this.host(job.hostId,job);
    if(job.kind==='command') {
      const value=(await this.remote.request(host,'command.cancel',{jobId:job.id})).commandJob;
      if(!value)throw new Error('未确认取消结果');this.apply(job,value);
    } else {
      if(!job.runId){const result=await this.remote.request(host,'run.lookup',{sessionId:job.sessionId,requestId:job.id});if(!result.accepted||!result.runId){job.status='unknown';job.error='委派请求尚未确认，已保留取消请求';this.save(job);return;}job.runId=result.runId;}
      await this.remote.request(host,'run.stop',{sessionId:job.sessionId,runId:job.runId});
      job.status='cancel_requested';this.save(job);
    }
  }
  verifyProject(hostId: string,directory: string,title: string): Promise<string> {
    const operation=this.projectQueue.then(async (): Promise<string> => {
      if(this.closed)throw new Error('任务服务已关闭');
      const host=this.host(hostId);const identity=targetKey(host);const verified=await this.remote.request(host,'directory.verify',{cwd:directory});
      if(this.closed||targetKey(this.host(hostId))!==identity)throw new Error('验证期间 SSH 机器已变化，请重新选择');
      if(!verified.cwd?.startsWith('/'))throw new Error('未能确认真实工作目录');
      const state=this.context.snapshot();
      const existing=state.projects.find((p: ProjectProfile): boolean=>p.locations.some(l=>!l.retired&&l.hostId===hostId&&l.directory===verified.cwd));
      if(existing){return JSON.stringify({projectId:existing.id,name:existing.name,hostId,directory:verified.cwd,directoryVerified:true,reused:true});}
      const project=bindProjectLocation(newProject(title),host,verified.cwd);
      await this.context.saveProject(project);
      return JSON.stringify({projectId:project.id,name:project.name,hostId,directory:verified.cwd,directoryVerified:true,reused:false});
    });
    this.projectQueue=operation.then(()=>{},()=>{});return operation;
  }
  observe(view: AgentView): void {
    if(this.closed||!view.snapshot||!Array.from(this.jobs.values()).some((job: ApplicationJob): boolean=>job.kind==='delegate'&&job.sessionId===view.taskId))return;
    this.projectionViews.set(view.taskId,view);if(this.projectionTimers.has(view.taskId))return;
    this.projectionTimers.set(view.taskId,setTimeout(()=>{
      this.projectionTimers.delete(view.taskId);const latest=this.projectionViews.get(view.taskId);this.projectionViews.delete(view.taskId);
      if(this.closed||!latest?.snapshot)return;
      const base=this.context.snapshot(),state=this.context.snapshot();const original=state.tasks.find((task: TaskSession): boolean=>task.id===view.taskId);
      if(!original)return;const next=projectAgentConversation(original,latest.snapshot);if(next===original)return;
      state.tasks=state.tasks.map((task: TaskSession): TaskSession=>task.id===next.id?next:task);
      this.context.commit(base,state).catch(()=>{});
    },100));
  }
  dispose(): void {this.closed=true;if(this.pollTimer!==-1)clearTimeout(this.pollTimer);this.pollTimer=-1;this.projectionTimers.forEach((timer: number)=>clearTimeout(timer));this.projectionTimers.clear();this.projectionViews.clear();}
}
