// Wire previews contain display content only, never provider signatures or metadata.
import {normalizedDiff} from './tool-diff.mjs';

export const TOOL_INPUT_LIMIT = 8000;
export const TOOL_OUTPUT_LIMIT = 16000;
export const MAX_CONTENT_BLOCKS = 1024;

export function contentText(value) {
  if (typeof value === 'string') return value;
  return Array.isArray(value) ? value.filter(part => part?.type === 'text').map(part => part.text ?? '').join('\n') : '';
}

/** Pi owns nested-call identity, order and status; render its bounded record inside the parent result. */
export function toolResultText(result) {
  const output = contentText(result?.content), nested = result?.nestedCalls;
  if (!nested) return output;
  const states = {ok:'完成', error:'失败', unfinished:'未完成'};
  const lines = nested.calls.map(call => {
    const args = call.arguments === undefined ? '参数未记录' : JSON.stringify(call.arguments);
    const duration = call.durationMs === undefined ? '' : ` · ${call.durationMs} ms`;
    return `${states[call.status]} · ${call.name}${duration}\n${args}${call.error ? '\n' + call.error : ''}`;
  });
  return [output, `子步骤 · ${nested.calls.length}${nested.complete ? '' : ' · 记录不完整'}`, ...lines].filter(Boolean).join('\n\n');
}

export function inputPreview(value) {
  const serialized = typeof value === 'string' ? value : JSON.stringify(value ?? {});
  return serialized.length > TOOL_INPUT_LIMIT ? serialized.slice(0, TOOL_INPUT_LIMIT) + '\n…' : serialized;
}

export function conversationContent(value) {
  if (typeof value === 'string') return value ? [{type:'text',text:value}] : [];
  if (!Array.isArray(value)) return [];
  let remaining = 64000;
  const preview = text => {const value=String(text??'').slice(0,Math.max(0,remaining));remaining-=value.length;return value;};
  return value.slice(0,MAX_CONTENT_BLOCKS).flatMap(part => {
    if (part?.type === 'text') return [{type:'text',text:preview(typeof part.text === 'string' ? part.text : '')}];
    if (part?.type === 'thinking') return [{type:'thinking',text:preview(typeof part.thinking === 'string' ? part.thinking : typeof part.text === 'string' ? part.text : '')}];
    if (part?.type === 'toolCall') {
      const id = part.toolCallId ?? part.id;
      if (typeof id !== 'string' || !id) return [];
      return [{type:'toolCall',toolCallId:id,toolName:part.toolName ?? part.name ?? '',
        ...(part.input !== undefined || part.arguments !== undefined ? {input:preview(inputPreview(part.input ?? part.arguments))} : {}),
        status:['running','completed','failed','interrupted'].includes(part.status) ? part.status : 'running',
        ...(typeof part.output === 'string' ? {output:part.output.slice(-TOOL_OUTPUT_LIMIT)} : {}),
        ...(normalizedDiff(part.diff)?{diff:normalizedDiff(part.diff)}:{})}];
    }
    if (part?.type === 'image' && typeof part.mimeType === 'string' && (typeof part.data === 'string' || typeof part.detailRef === 'string')) {
      return [{type:'image',mimeType:part.mimeType,
        ...(typeof part.data === 'string' ? {data:part.data} : {detailRef:part.detailRef}),
        ...(typeof part.toolCallId === 'string' ? {toolCallId:part.toolCallId} : {})}];
    }
    return [];
  });
}

/** Keep image bytes in native Pi history; the phone fetches previews and originals on demand. */
export function conversationImageRefs(content, entryId, toolCallId) {
  if (!Array.isArray(content)) return [];
  return content.slice(0,MAX_CONTENT_BLOCKS).flatMap((block,index) =>
    block?.type === 'image' && /^image\/(png|jpeg|gif|webp)$/.test(block.mimeType ?? '') &&
    typeof block.data === 'string' && block.data.length > 0 && block.data.length <= 28 * 1024 * 1024 ?
      [{type:'image',mimeType:block.mimeType,detailRef:entryId+':'+index,...(toolCallId ? {toolCallId} : {})}] : []);
}

export function hasConversationContent(message) {
  return !!message.error || !!message.text?.trim() || !!message.content?.some(block =>
    block.type === 'toolCall' || (block.type === 'image' && !!(block.data || block.detailRef)) || !!block.text?.trim());
}
