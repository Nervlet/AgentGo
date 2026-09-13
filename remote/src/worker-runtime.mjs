import { randomUUID } from 'node:crypto';
import { createPiRun } from './pi-adapter.mjs';
import { redact, SecretSafeText } from './secrets.mjs';
import { RemoteError } from './errors.mjs';
const contentText=value=>typeof value==='string'?value:Array.isArray(value)?value.filter(part=>part.type==='text').map(part=>part.text??'').join('\n'):'';
export function createWorkerRun(config,send,{createRun=createPiRun}={}) {
  const secret=config.credential.apiKey;
  const approvals=new Map();let agent,stopping=false,messageId='',number=0,pending='',timer;
  let safeText=new SecretSafeText(secret,delta=>{pending+=delta;schedule();});
  function publish(eventType,data){send({type:'event',eventType,data:redact(data,secret)});}
  function schedule(){if(!timer)timer=setTimeout(flush,80);}
  function flush(){if(timer)clearTimeout(timer);timer=null;if(pending){publish('message.delta',{messageId,delta:pending});pending='';}}
  function finishText(){safeText.flush();flush();}
  function ensureMessage(){if(!messageId)messageId='assistant-'+config.runId+'-'+(++number);}
  function event(event){
    if(event.type==='message_start'&&event.message?.role==='assistant'){
      finishText();messageId='assistant-'+config.runId+'-'+(++number);safeText=new SecretSafeText(secret,delta=>{pending+=delta;schedule();});
    } else if(event.type==='message_update'&&event.assistantMessageEvent?.type==='text_delta'){
      ensureMessage();safeText.push(event.assistantMessageEvent.delta);
    } else if(event.type==='message_end'&&event.message?.role==='assistant'){
      ensureMessage();finishText();publish('message.completed',{messageId,text:contentText(event.message.content)});messageId='';
    } else if(event.type==='tool_execution_start'){
      finishText();publish('tool.started',{toolCallId:event.toolCallId,toolName:event.toolName,input:event.args});
    } else if(event.type==='tool_execution_update'){
      // Pi updates may be full accumulated output; each event is a bounded replacement preview.
      publish('tool.output',{toolCallId:event.toolCallId,text:contentText(event.partialResult?.content).slice(-8000)});
    } else if(event.type==='tool_execution_end'){
      publish('tool.completed',{toolCallId:event.toolCallId,toolName:event.toolName,isError:!!event.isError,text:contentText(event.result?.content).slice(-16000)});
    }
  }
  function requestApproval(input){
    if(stopping)return Promise.resolve('cancel');
    if(Buffer.byteLength(JSON.stringify(input))>64*1024)throw new RemoteError('TOOL_INPUT_LIMIT','此操作参数过大，无法完整展示审批，已停止');
    finishText();const approvalId=randomUUID();
    return new Promise(resolve=>{approvals.set(approvalId,resolve);send(redact({type:'approval',approvalId,...input},secret));});
  }
  return {
    async run(){
      try{
        agent=await createRun(config,{requestApproval,onEvent:event});
        if(stopping){await agent.abort();return;}
        await agent.prompt();
      }catch(error){
        if(!stopping) return {code:error instanceof RemoteError?error.code:'AGENT_ERROR',message:error instanceof RemoteError?redact(error.message,secret):'Agent 请求失败，请检查模型配置与远端网络'};
      }finally{finishText();agent?.dispose();for(const resolve of approvals.values())resolve('cancel');approvals.clear();}
    },
    async stop(){stopping=true;for(const resolve of approvals.values())resolve('cancel');approvals.clear();await agent?.abort();},
    respond(message){const resolve=approvals.get(message.approvalId);if(resolve){approvals.delete(message.approvalId);resolve(['allow','deny'].includes(message.decision)?message.decision:'cancel');}}
  };
}
