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
