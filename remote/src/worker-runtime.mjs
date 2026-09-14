import { createPiRun } from './pi-adapter.mjs';
import { redact, SecretSafeText } from './secrets.mjs';
import { RemoteError, fail } from './errors.mjs';
import { contentText, conversationContent, inputPreview, TOOL_INPUT_LIMIT, TOOL_OUTPUT_LIMIT, MAX_CONTENT_BLOCKS } from './conversation-content.mjs';

export function createWorkerRun(config, send, {createRun=createPiRun}={}) {
  const secret = config.credential.apiKey;
  let agent, stopping=false, messageId='', number=0, timer, lastMessageError;
  let streams = new Map(), pending = [];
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
    if (contentIndex >= MAX_CONTENT_BLOCKS) fail('STATE_LIMIT', '消息内容块数量达到上限');
    const key=contentIndex+':'+contentType;
    if (!streams.has(key)) {
      const id=messageId;
      streams.set(key,{contentIndex,contentType,safe:new SecretSafeText(secret,delta=>{
        const previous=pending.at(-1);
        if (previous?.messageId===id && previous.contentIndex===contentIndex && previous.contentType===contentType) previous.delta+=delta;
        else pending.push({messageId:id,delta,contentIndex,contentType});
        schedule();
      })});
    }
    return streams.get(key);
  }
  function event(event) {
    if (event.type==='message_start' && event.message?.role==='assistant') {
      finishText();messageId='assistant-'+config.runId+'-'+(++number);streams=new Map();
    } else if (event.type==='message_update') {
      const update=event.assistantMessageEvent;
      if (update?.type==='text_delta' || update?.type==='thinking_delta') {
        ensureMessage();streamFor(update).safe.push(update.delta);
      } else if (update?.type==='text_end' || update?.type==='thinking_end') {
        ensureMessage();streamFor(update).safe.flush();flush();
      }
    } else if (event.type==='message_end' && event.message?.role==='assistant') {
      ensureMessage();finishText();
      const message=event.message;
      const status=message.stopReason==='error' ? 'failed' : message.stopReason==='aborted' ? 'interrupted' : 'completed';
      const error=message.errorMessage || (status==='failed' ? '模型请求失败' : undefined);
      // Redact before any preview clipping, including structured tool arguments.
      const content=conversationContent(redact(message.content,secret));
      publish('message.completed',{messageId,text:contentText(content),content,status,...(error ? {error} : {})});
      lastMessageError=status==='failed' ? {code:'AGENT_ERROR',message:redact(error,secret)} : undefined;
      messageId='';streams=new Map();
    } else if (event.type==='tool_execution_start') {
      finishText();
      const input=redact(event.args,secret);
      const preview=inputPreview(input);
      publish('tool.started',{toolCallId:event.toolCallId,toolName:event.toolName,input:preview.length>TOOL_INPUT_LIMIT ? preview : input});
    } else if (event.type==='tool_execution_update') {
      // Pi updates are replacement previews; sanitize the full value before clipping.
      publish('tool.output',{toolCallId:event.toolCallId,text:redact(contentText(event.partialResult?.content),secret).slice(-8000)});
    } else if (event.type==='tool_execution_end') {
      publish('tool.completed',{toolCallId:event.toolCallId,toolName:event.toolName,isError:!!event.isError,text:redact(contentText(event.result?.content),secret).slice(-TOOL_OUTPUT_LIMIT)});
    }
  }
  return {
    async run() {
      try {
        agent=await createRun(config,{onEvent:event});
        if (stopping) { await agent.abort();return; }
        await agent.prompt();
        if (!stopping) return lastMessageError;
      } catch (error) {
        if (!stopping) return {code:error instanceof RemoteError ? error.code : 'AGENT_ERROR',message:error instanceof RemoteError ? redact(error.message,secret) : 'Agent 请求失败，请检查模型配置与远端网络'};
      } finally { finishText();agent?.dispose(); }
    },
    async stop() { stopping=true;await agent?.abort(); }
  };
}
