import {fork} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {workerEnvironment} from './environment.mjs';
import {normalizeModel,normalizeCredential} from './model.mjs';
import {fail} from './errors.mjs';
import {cleanSessionTitle} from '../../../plugins/packages/session-naming/src/core.mjs';
const workerFile=fileURLToPath(new URL('./session-title-worker.mjs',import.meta.url));
/** Read-only background model calls. A name never holds a workspace lease or creates a Pi session. */
export class SessionTitleService {
  constructor(store,{environment=()=>({}),workerFactory,timeoutMs=20000}={}){
    this.store=store;this.environment=environment;this.timeoutMs=timeoutMs;this.jobs=new Map();
    this.workerFactory=workerFactory??(env=>fork(workerFile,[],{stdio:['ignore','ignore','ignore','ipc'],env,serialization:'json'}));
  }
  async generate(params){
    const snapshot=this.store.snapshot(params.sessionId);
    if(snapshot.activeRunId)fail('RUN_ACTIVE','请等当前回复完成后生成标题');
    if(this.jobs.has(snapshot.sessionId))return this.jobs.get(snapshot.sessionId).promise;
    if(this.jobs.size>=3)fail('CAPACITY_EXCEEDED','标题生成繁忙，请稍后重试');
    const model=normalizeModel(params.model),credential=normalizeCredential(model,params.credential);
    // Send bounded visible conversation data; never forward tool bodies or reasoning.
    const history=this.store.record(snapshot.sessionId).history;
    const first=history.messages.find(ref=>ref.role==='user');
    if(first&&!snapshot.messages.some(message=>message.piEntryId===first.id))snapshot.messages.unshift(history.project(first));
    const visible=snapshot.messages.filter(m=>['user','assistant'].includes(m.role)&&m.text&&!['failed','interrupted'].includes(m.status));
    const messages=(visible.length>6?[visible[0],...visible.slice(-5)]:visible).map(m=>({role:m.role,text:m.text.slice(0,1800)}));
    const child=this.workerFactory({...workerEnvironment(),...this.environment()});
    let resolve;
    const promise=new Promise(r=>{resolve=r;});
    const job={child,promise,finish:undefined,timer:undefined};
    let done=false;
    job.finish=title=>{
      if(done)return;done=true;clearTimeout(job.timer);
      if(this.jobs.get(snapshot.sessionId)===job)this.jobs.delete(snapshot.sessionId);
      try{child.kill();}catch{}
      let valid=false;
      try{const current=this.store.snapshot(snapshot.sessionId);valid=current.latestSeq===snapshot.latestSeq&&!current.activeRunId;}catch{}
      resolve({title:valid?cleanSessionTitle(title):null});
    };
    this.jobs.set(snapshot.sessionId,job);
    job.timer=setTimeout(()=>job.finish(null),this.timeoutMs);
    child.on('message',value=>job.finish(value?.title));child.on('error',()=>job.finish(null));child.on('exit',()=>job.finish(null));
    try{child.send({type:'generate',messages,currentTitle:snapshot.title,model,credential},error=>{if(error)job.finish(null);});}
    catch{job.finish(null);}
    return promise;
  }
  cancel(sessionId){this.jobs.get(sessionId)?.finish(null);}
  close(){for(const id of [...this.jobs.keys()])this.cancel(id);}
}
