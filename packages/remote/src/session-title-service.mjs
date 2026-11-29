import {fork} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {workerEnvironment} from './environment.mjs';
import {normalizeModel,normalizeCredential} from './model.mjs';
import {fail} from './errors.mjs';
import {cleanSessionTitle} from '../../../plugins/packages/session-naming/src/core.mjs';
import {cleanPromptSuggestion, SUGGESTION_TIMEOUT_MS} from '../../../plugins/packages/session-naming/src/prompt-suggestion.mjs';
const workerFile=fileURLToPath(new URL('./session-title-worker.mjs',import.meta.url));
function suggestionReply(snapshot, runId){
  if(!runId||snapshot.status!=='idle'||snapshot.activeRunId||snapshot.lastError||snapshot.queue?.some(m=>m.status==='queued'))return undefined;
  const last=snapshot.messages.findLast(m=>m.role==='user'||m.role==='assistant'&&m.text?.trim());
  return last?.role==='assistant'&&last.status==='completed'&&last.runId===runId?last:undefined;
}
/** Read-only background model calls. A name never holds a workspace lease or creates a Pi session. */
export class SessionTitleService {
  constructor(store,{environment=()=>({}),workerFactory,timeoutMs=20000}={}){
    this.store=store;this.environment=environment;this.timeoutMs=timeoutMs;this.jobs=new Map();
    this.workerFactory=workerFactory??(env=>fork(workerFile,[],{stdio:['ignore','ignore','ignore','ipc'],env,serialization:'json'}));
  }
  async generate(params, purpose='title'){
    const snapshot=this.store.snapshot(params.sessionId);
    const suggestion=purpose==='suggestion', key=purpose+':'+snapshot.sessionId;
    const reply=suggestion?suggestionReply(snapshot,params.runId):undefined;
    if(suggestion&&!reply)return {suggestion:null};
    if(snapshot.activeRunId)fail('RUN_ACTIVE','请等当前回复完成后生成标题');
    if(this.jobs.has(key))return this.jobs.get(key).promise;
    if(this.jobs.size>=3)fail('CAPACITY_EXCEEDED','标题生成繁忙，请稍后重试');
    const model=normalizeModel(params.model),credential=normalizeCredential(model,params.credential);
    // Send bounded visible conversation data; never forward tool bodies or reasoning.
    const history=this.store.record(snapshot.sessionId).history;
    const first=history.messages.find(ref=>ref.role==='user');
    if(!suggestion&&first&&!snapshot.messages.some(message=>message.piEntryId===first.id))snapshot.messages.unshift(history.project(first));
    const visible=snapshot.messages.filter(m=>['user','assistant'].includes(m.role)&&m.text&&!['failed','interrupted'].includes(m.status));
    const chosen=suggestion?visible.slice(-4):visible.length>6?[visible[0],...visible.slice(-5)]:visible;
    const messages=chosen.map(m=>({role:m.role,text:m.text.slice(0,1800)}));
    const child=this.workerFactory({...workerEnvironment(),...this.environment()});
    let resolve;
    const promise=new Promise(r=>{resolve=r;});
    const job={child,promise,finish:undefined,timer:undefined};
    let done=false;
    job.finish=title=>{
      if(done)return;done=true;clearTimeout(job.timer);
      if(this.jobs.get(key)===job)this.jobs.delete(key);
      try{child.kill();}catch{}
      let valid=false;
      try{
        const current=this.store.snapshot(snapshot.sessionId);
        if(reply){
          // Metadata such as automatic naming can change while the same reply remains current.
          const latest=suggestionReply(current,reply.runId);
          valid=!!latest&&latest.id===reply.id&&latest.text===reply.text;
        }else valid=current.latestSeq===snapshot.latestSeq&&!current.activeRunId;
      }catch{}
      resolve(suggestion?{suggestion:valid?cleanPromptSuggestion(title):null}:{title:valid?cleanSessionTitle(title):null});
    };
    this.jobs.set(key,job);
    job.timer=setTimeout(()=>job.finish(null),suggestion?Math.min(this.timeoutMs,SUGGESTION_TIMEOUT_MS+2000):this.timeoutMs);
    child.on('message',value=>job.finish(suggestion?value?.suggestion:value?.title));
    child.on('error',()=>job.finish(null));child.on('exit',()=>job.finish(null));
    try{child.send({type:'generate',purpose,messages,currentTitle:snapshot.title,model,credential},error=>{if(error)job.finish(null);});}
    catch{job.finish(null);}
    return promise;
  }
  cancel(sessionId,purpose='title'){this.jobs.get(purpose+':'+sessionId)?.finish(null);}
  cancelAll(sessionId){this.cancel(sessionId);this.cancel(sessionId,'suggestion');}
  close(){for(const job of this.jobs.values())job.finish(null);}
}
