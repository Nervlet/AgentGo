import {patchDiff,normalizedDiff} from './tool-diff.mjs';
import path from 'node:path';
import { createPiRun } from './pi-adapter.mjs';
import { redact, SecretSafeText } from './secrets.mjs';
import { RemoteError, fail } from './errors.mjs';
import { artifactImageBlock } from './artifacts.mjs';
import { contentText, toolResultText, conversationContent, conversationImageRefs, inputPreview, TOOL_INPUT_LIMIT, TOOL_OUTPUT_LIMIT, MAX_CONTENT_BLOCKS } from './conversation-content.mjs';

export function createWorkerRun(config, send, {createRun=createPiRun,integrate}={}) {
  const secret = config.credential.apiKey;
  let agent, stopping=false, messageId='', number=0, timer, lastMessageError;
  let streams = new Map(), pending = [], previewRemaining=64000;
  let inputs=[],initialUserSeen=['continue','retry'].includes(config.operation),finished=false,rebuilding=false,integrating=false;
  async function dispatch(item){item.phase='submitting';const expanded=await agent.enqueue(item.mode,item.prompt,item.images);item.expanded=typeof expanded==='string'?expanded:item.prompt;item.phase='submitted';}
  function reconcileQueue(event){
    if(rebuilding)return;
    for(const mode of ['steer','followUp']){
      const remaining=[...(mode==='steer'?event.steering:event.followUp)];
      for(const item of [...inputs].reverse().filter(item=>item.status==='queued'&&item.phase==='submitted'&&item.mode===mode)){
        const index=remaining.lastIndexOf(item.expanded??item.prompt);if(index>=0)remaining.splice(index,1);else item.phase='taken';
      }
    }
  }
  const contexts=[],toolInputs=new Map();
  const inputText=message=>contentText(message?.content);
  function queueState(item,status,error){item.status=status;send({type:'queue',requestId:item.requestId,status,...(error?{error:redact(error,secret)}:{})});}
  function usage(raw){
    if(!raw)return;const count=value=>Number.isFinite(value)&&value>=0?value:0;
    const tokens=Object.fromEntries(['input','output','cacheRead','cacheWrite','total'].map(key=>[key,count(raw.tokens?.[key])]));
    const c=raw.contextUsage;publish('session.usage',{usage:{tokens,cost:count(raw.cost),...(c?{contextUsage:{tokens:c.tokens===null?null:count(c.tokens),contextWindow:count(c.contextWindow),percent:c.percent===null?null:count(c.percent)}}:{})}});
  }
  function publish(eventType, data) { send({type:'event',eventType,data:redact(data,secret)}); }
  function schedule() { if (!timer) timer=setTimeout(flush,80); }
  function flush() {
    if (timer) clearTimeout(timer);
    timer=null;
    const updates=pending;pending=[];
    for (const update of updates) publish('message.delta',update);
  }
  function finishText() { for (const stream of streams.values()) stream.safe.flush();flush(); }
  function ensureMessage() { if (!messageId) messageId='assistant-'+config.runId+'-'+(++number); }
  function streamFor(update) {
    const contentType=update.type.startsWith('thinking') ? 'thinking' : 'text';
    let contentIndex=Number.isInteger(update.contentIndex) && update.contentIndex >= 0 ? update.contentIndex : undefined;
    if (contentIndex === undefined) contentIndex=[...streams.values()].find(stream=>stream.contentType===contentType)?.contentIndex ?? streams.size;
    if (contentIndex >= MAX_CONTENT_BLOCKS) return {safe:{push(){},flush(){}}};
    const key=contentIndex+':'+contentType;
    if (!streams.has(key)) {
      const id=messageId;
      streams.set(key,{contentIndex,contentType,safe:new SecretSafeText(secret,delta=>{
        delta=delta.slice(0,Math.max(0,previewRemaining));previewRemaining-=delta.length;if(!delta)return;
        const previous=pending.at(-1);
        if (previous?.messageId===id && previous.contentIndex===contentIndex && previous.contentType===contentType) previous.delta+=delta;
        else pending.push({messageId:id,delta,contentIndex,contentType});
        schedule();
      })});
    }
    return streams.get(key);
  }
  function event(event) {
    // Follow Pi's presentation: nested executions belong to their parent's result,
    // never independent assistant messages. Pi persists them as nestedCalls.
    if (event.type.startsWith('tool_execution_') && event.parentToolCallId) return;
    if(event.type==='nervlet_artifact'){
      const block=artifactImageBlock(event.record);
      if(block)publish('artifact.presented',{messageId:'pi-'+event.entryId,piEntryId:event.entryId,content:[block]});
    }else if(event.type==='nervlet_session_replaced'){send({type:'replaced'});
    }else if(event.type==='nervlet_changes'){send({type:'history'});
    }else if(event.type==='queue_update'){reconcileQueue(event);
    }else if(event.type==='message_start'&&event.message?.role==='user'){
      let id='user-'+config.runId;
      if(!initialUserSeen)initialUserSeen=true;
      else{
        const prompt=inputText(event.message);
        const item=inputs.find(item=>item.status==='queued'&&item.phase==='taken'&&(item.expanded??item.prompt)===prompt)??inputs.find(item=>item.status==='queued'&&item.mode==='steer'&&(item.expanded??item.prompt)===prompt)??inputs.find(item=>item.status==='queued'&&(item.expanded??item.prompt)===prompt);
        if(!item)return;
        id=item.messageId;queueState(item,'delivered');publish('message.user',{messageId:id,text:item.prompt,requestId:item.requestId,...(item.images?.length?{images:item.images}:{})});
      }
      contexts.push({id,message:event.message,text:inputText(event.message)});
    }else if(event.type==='nervlet_message_entry'){
      if(event.message?.role==='toolResult'){
        const content=conversationImageRefs(event.message.content,event.entryId,event.message.toolCallId);
        if(content.length || event.message.nestedCalls)publish('tool.completed',{toolCallId:event.message.toolCallId,toolName:event.message.toolName,
          text:toolResultText(redact(event.message,secret)).slice(-TOOL_OUTPUT_LIMIT),isError:!!event.message.isError,content});
        return;
      }
      const index=contexts.findIndex(item=>item.message===event.message||(item.text===inputText(event.message)&&item.message.timestamp===event.message.timestamp));
      if(index>=0){const [item]=contexts.splice(index,1);publish('message.context',{messageId:item.id,piEntryId:event.entryId});}
    }else if(event.type==='nervlet_usage'){usage(event.usage);
    }else if(event.type==='compaction_start'){publish('session.activity',{activity:{type:'compacting',message:event.reason==='manual'?'正在整理上下文':'正在自动整理上下文'}});
    }else if(event.type==='compaction_end'){
      publish('session.activity',{activity:{type:'idle',...(event.result?{summary:String(event.result.summary??'').slice(0,8000),tokensBefore:event.result.tokensBefore}:{}),message:event.errorMessage?'上下文整理失败':event.aborted?'已取消上下文整理':'上下文已整理'}});usage(agent?.usage?.());
    }else if(event.type==='auto_retry_start'){publish('session.activity',{activity:{type:'retrying',attempt:event.attempt,maxAttempts:event.maxAttempts,delayMs:event.delayMs,message:'模型请求暂未成功，正在重试'}});
    }else if(event.type==='auto_retry_end'){publish('session.activity',{activity:{type:'idle',message:event.success?'已恢复响应':'重试已结束'}});
    }else if (event.type==='message_start' && event.message?.role==='assistant') {
      finishText();messageId='assistant-'+config.runId+'-'+(++number);streams=new Map();previewRemaining=64000;
    } else if (event.type==='message_update') {
      const update=event.assistantMessageEvent;
      if (update?.type==='text_delta' || update?.type==='thinking_delta') {
        ensureMessage();streamFor(update).safe.push(update.delta);
      } else if (update?.type==='text_end' || update?.type==='thinking_end') {
        ensureMessage();streamFor(update).safe.flush();flush();
      }
    } else if (event.type==='message_end' && event.message?.role==='assistant') {
      ensureMessage();finishText();
      const message=event.message;contexts.push({id:messageId,message,text:inputText(message)});
      const status=message.stopReason==='error' ? 'failed' : message.stopReason==='aborted' ? 'interrupted' : 'completed';
      const error=message.errorMessage || (status==='failed' ? '模型请求失败' : undefined);
      // Redact before any preview clipping, including structured tool arguments.
      const content=conversationContent(redact(message.content,secret));
      publish('message.completed',{messageId,text:contentText(content),content,status,...(error ? {error} : {})});
      lastMessageError=status==='failed' ? {code:'AGENT_ERROR',message:redact(error,secret)} : undefined;
      messageId='';streams=new Map();
    } else if (event.type==='tool_execution_start') {
      finishText();
      if(['edit','write'].includes(event.toolName)&&typeof event.args?.path==='string')toolInputs.set(event.toolCallId,{path:path.resolve(config.cwd??'.',event.args.path),toolName:event.toolName});
      const input=redact(event.args,secret);
      const preview=inputPreview(input);
      publish('tool.started',{toolCallId:event.toolCallId,toolName:event.toolName,input:preview.length>TOOL_INPUT_LIMIT ? preview : input});
    } else if (event.type==='tool_execution_update') {
      // Pi updates are replacement previews; sanitize the full value before clipping.
      publish('tool.output',{toolCallId:event.toolCallId,text:redact(contentText(event.partialResult?.content),secret).slice(-8000)});
    } else if (event.type==='tool_execution_end') {
      const input=toolInputs.get(event.toolCallId);toolInputs.delete(event.toolCallId);
      const raw=!event.isError&&input?(event.result?.details?.agentgoDiff??(input.toolName==='edit'?patchDiff(redact(input.path,secret),redact(event.result?.details?.patch,secret)):undefined)):undefined;
      const diff=normalizedDiff(redact(raw,secret));
      publish('tool.completed',{toolCallId:event.toolCallId,toolName:event.toolName,isError:!!event.isError,text:redact(contentText(event.result?.content),secret).slice(-TOOL_OUTPUT_LIMIT),...(diff?{diff}:{})});
    }
  }
  return {
    async run() {
      try {
        agent=await createRun(config,{onEvent:event});
        if (stopping) { await agent.abort();return; }
        for(const item of inputs.filter(item=>item.status==='queued'))await dispatch(item);
        if(config.operation==='compact')await agent.compact();
        else if(['continue','retry'].includes(config.operation))await agent.recover();
        else if(!['integrate','revert'].includes(config.operation))await agent.prompt();
        if(config.workspace&&config.operation!=='compact'&&!stopping&&!lastMessageError&&integrate){
          integrating=true;await integrate(redact(agent.completion?.(),secret));
        }
        usage(agent.usage?.());
        if (!stopping) return lastMessageError;
      } catch (error) {
        if (!stopping) return {code:error instanceof RemoteError ? error.code : 'AGENT_ERROR',message:error instanceof RemoteError ? redact(error.message,secret) : 'Agent 请求失败，请检查模型配置与远端网络'};
      } finally { finished=true;finishText();await agent?.dispose(); }
    },
    async repairIntegration(prompt){
      if(!integrating||stopping||finished)fail('WORKSPACE_STOPPED','合入已停止');
      lastMessageError=undefined;await agent.prompt(prompt);
      if(lastMessageError)fail(lastMessageError.code,lastMessageError.message);
      return redact(agent.completion?.(),secret);
    },
    async enqueue(item){
      if(inputs.some(existing=>existing.requestId===item.requestId))return;
      if(stopping||finished||integrating||config.operation==='compact'){queueState(item,'failed','任务已结束或正在整理、合入，消息未执行');return;}
      const input={...item,status:'queued',phase:'waiting'};inputs.push(input);
      try{if(agent)await dispatch(input);}catch(error){queueState(input,'failed',error instanceof RemoteError?error.message+'，消息未执行':'无法加入执行队列，消息未执行');}
    },
    async cancel(requestId){
      const item=inputs.find(item=>item.requestId===requestId&&item.status==='queued');if(!item||item.phase==='taken')return;
      queueState(item,'cancelled');
      if(agent)try{rebuilding=true;const rebuilt=agent.replaceQueue(inputs.filter(input=>input.status==='queued'&&input.phase==='submitted'));rebuilding=false;await rebuilt;}catch{
        rebuilding=false;for(const pending of inputs.filter(input=>input.status==='queued'&&input.phase!=='taken'))queueState(pending,'failed','队列更新失败，消息未执行');await agent.abort();
      }
    },
    async stop() { stopping=true;await agent?.abort(); }
  };
}
