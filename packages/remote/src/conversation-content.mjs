// The journal stores display content only, never provider signatures or metadata.
import {normalizedDiff} from './tool-diff.mjs';
import { fail } from './errors.mjs';

export const TOOL_INPUT_LIMIT = 8000;
export const TOOL_OUTPUT_LIMIT = 16000;
export const MAX_CONTENT_BLOCKS = 1024;

export function contentText(value) {
  if (typeof value === 'string') return value;
  return Array.isArray(value) ? value.filter(part => part?.type === 'text').map(part => part.text ?? '').join('\n') : '';
}

export function inputPreview(value) {
  const serialized = typeof value === 'string' ? value : JSON.stringify(value ?? {});
  return serialized.length > TOOL_INPUT_LIMIT ? serialized.slice(0, TOOL_INPUT_LIMIT) + '\n…' : serialized;
}

export function conversationContent(value) {
  if (typeof value === 'string') return value ? [{type:'text',text:value}] : [];
  if (!Array.isArray(value)) return [];
  if (value.length > MAX_CONTENT_BLOCKS) fail('STATE_LIMIT', '消息内容块数量达到上限');
  return value.flatMap(part => {
    if (part?.type === 'text') return [{type:'text',text:typeof part.text === 'string' ? part.text : ''}];
    if (part?.type === 'thinking') return [{type:'thinking',text:typeof part.thinking === 'string' ? part.thinking : typeof part.text === 'string' ? part.text : ''}];
    if (part?.type === 'toolCall') {
      const id = part.toolCallId ?? part.id;
      if (typeof id !== 'string' || !id) return [];
      return [{type:'toolCall',toolCallId:id,toolName:part.toolName ?? part.name ?? '',
        ...(part.input !== undefined || part.arguments !== undefined ? {input:inputPreview(part.input ?? part.arguments)} : {}),
        status:['running','completed','failed','interrupted'].includes(part.status) ? part.status : 'running',
        ...(typeof part.output === 'string' ? {output:part.output.slice(-TOOL_OUTPUT_LIMIT)} : {}),
        ...(normalizedDiff(part.diff)?{diff:normalizedDiff(part.diff)}:{})}];
    }
    if (part?.type === 'image' && typeof part.data === 'string' && typeof part.mimeType === 'string') {
      return [{type:'image',data:part.data,mimeType:part.mimeType}];
    }
    return [];
  });
}

export function hasConversationContent(message) {
  return !!message.error || !!message.text?.trim() || !!message.content?.some(block =>
    block.type === 'toolCall' || (block.type === 'image' && !!block.data) || !!block.text?.trim());
}

// Pre-0.1.5 journals did not count tool events toward their snapshot budget.
// This changes only the reconstructed display projection; the journal and all
// conversation text remain intact. Leave room for another bounded live update.
export function boundRestoredConversation(snapshot, limit=2*1024*1024) {
  const bytes=value=>Buffer.byteLength(JSON.stringify(value));
  let size=bytes(snapshot);
  if (size <= limit) return false;
  const target=limit-64*1024;
  for(const message of snapshot.messages)for(const block of message.content??[]){if(size<=target)break;if(block.diff?.patch){const original=bytes(block.diff);block.diff={...block.diff,patch:'',truncated:true};size+=bytes(block.diff)-original;}}
  for (const field of ['output','input']) {
    for (const message of snapshot.messages) {
      for (const block of message.content ?? []) {
        if (size <= target) return true;
        if (block.type !== 'toolCall' || typeof block[field] !== 'string') continue;
        const original=block[field];
        const preview=field === 'output' ? original.slice(-512) : original.slice(0,512);
        const shortened='…（较早的工具'+(field === 'output' ? '输出' : '输入')+'已缩短，完整记录保留在远端）\n'+preview;
        if (bytes(shortened) >= bytes(original)) continue;
        block[field]=shortened;size+=bytes(shortened)-bytes(original);
      }
    }
  }
  if (size <= limit) return true;

  // In very long legacy histories, IDs and message envelopes alone can exceed
  // the budget. Replace only older tool-only display envelopes with summaries.
  const removed=new Set(), summaries=new Map();
  for (const message of snapshot.messages) {
    if (size <= target) break;
    if (message.role !== 'assistant' || message.text.trim() || message.error || !message.content?.length ||
      !message.content.every(block=>block.type === 'toolCall')) continue;
    let summary=summaries.get(message.runId);
    if (summary) size-=bytes(summary.message)+1;
    else {
      summary={firstId:message.id,count:0,message:{id:'tool-history-'+message.runId,role:'assistant',text:'',runId:message.runId,
        createdAt:message.createdAt,status:'completed',content:[{type:'toolCall',toolCallId:'history-'+message.runId,
          toolName:'早期工具记录',status:'completed',output:''}]}};
      summaries.set(message.runId,summary);
    }
    summary.count+=message.content.length;
    const statuses=[summary.message.content[0].status,...message.content.map(block=>block.status)];
    summary.message.content[0].status=statuses.includes('failed') ? 'failed' : statuses.includes('running') ? 'running' : statuses.includes('interrupted') ? 'interrupted' : 'completed';
    summary.message.content[0].output='已收起 '+summary.count+' 条较早的工具记录；完整执行记录保留在远端。';
    size+=bytes(summary.message)+1-bytes(message)-1;removed.add(message);
  }
  if (removed.size) snapshot.messages=snapshot.messages.flatMap(message=>{
    if (!removed.has(message)) return [message];
    const summary=summaries.get(message.runId);
    return message.id === summary.firstId ? [summary.message] : [];
  });
  size=bytes(snapshot);
  if (size > limit && summaries.size > 1) {
    // Preserve one explicit notice when many tiny turns leave no space for an
    // envelope per turn. It describes the session as a whole, not a tool result.
    const entries=[...summaries.values()], first=entries[0].message;
    const count=entries.reduce((total,entry)=>total+entry.count,0);
    first.content[0].toolName='会话历史记录';
    first.content[0].output='已收起本会话较早的 '+count+' 条工具记录；完整执行记录保留在远端。';
    const statuses=entries.map(entry=>entry.message.content[0].status);
    first.content[0].status=statuses.includes('failed') ? 'failed' : statuses.includes('running') ? 'running' : statuses.includes('interrupted') ? 'interrupted' : 'completed';
    const others=new Set(entries.slice(1).map(entry=>entry.message));
    snapshot.messages=snapshot.messages.filter(message=>!others.has(message));
  }
  if (bytes(snapshot) > limit) {
    // These optional statuses were not present in old text-only snapshots.
    for (const message of snapshot.messages) if (!message.content && message.status === 'completed' && !message.error) delete message.status;
  }
  // A formerly full 2 MiB text history can require a few extra notice bytes;
  // preserve it within the 4 MiB transport frame rather than dropping text.
  if (bytes(snapshot) > 3*1024*1024) fail('STATE_LIMIT', '历史会话内容过大，完整记录已保留');
  return true;
}

// Reclaim display space only. Full tool events and the Pi context stay on disk.
// Keep recent tools and anything still running intact; journal each preview change
// so live clients and a restart reconstruct the same bounded display.
export function planToolPreviewTrim(snapshot, projectedBytes, eventData, target=1536*1024) {
  const bytes=value=>Buffer.byteLength(JSON.stringify(value));
  const previews=[];
  let reclaimed=0;
  for(const message of snapshot.messages.slice(0,-8)) {
    if(message.id===eventData.messageId)continue;
    for(const block of message.content??[]) {
      if(block.type!=='toolCall'||block.status==='running'||block.toolCallId===eventData.toolCallId)continue;
      const patch={messageId:message.id,toolCallId:block.toolCallId};
      for(const field of ['output','input']) {
        if(typeof block[field]!=='string'||block[field].length<=640)continue;
        const shortened='…（较早的工具'+(field==='output'?'输出':'输入')+'已缩短，完整记录保留在远端）\n'+
          (field==='output'?block[field].slice(-512):block[field].slice(0,512));
        if(bytes(shortened)<bytes(block[field]))patch[field]=shortened;
      }
      if(block.diff?.patch)patch.diff={...block.diff,patch:'',truncated:true};
      if(Object.keys(patch).length===2)continue;
      const {messageId,toolCallId,...changes}=patch;
      reclaimed+=bytes(block)-bytes({...block,...changes});previews.push(patch);
      if(projectedBytes-reclaimed<=target)return previews;
      if(previews.length>=512||bytes(previews)>1024*1024)return [];
    }
  }
  return projectedBytes-reclaimed<=2*1024*1024-64*1024?previews:[];
}
