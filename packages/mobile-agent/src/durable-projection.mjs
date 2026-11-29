import { ARTIFACT_ENTRY, artifactImageBlock } from '../../remote/src/artifacts.mjs';

export function projectArtifact(entry, runId) {
  if (entry.kind !== ARTIFACT_ENTRY) return undefined;
  const block = artifactImageBlock(entry.data);
  return block && { id: 'durable-entry-' + entry.id + '-artifact', piEntryId: String(entry.id), role: 'assistant',
    runId, text: '', content: [block], createdAt: entry.data.createdAt ?? '', status: 'completed' };
}

export const plain = content => typeof content === 'string' ? content : (content ?? []).filter(block => block.type === 'text').map(block => block.text).join('\n');
export const imageRefs = (content,entryId,modelIndex,toolCallId) => (Array.isArray(content)?content:[]).slice(0,1024).flatMap((block,index)=>
  block?.type==='image' && /^image\/(png|jpeg|gif|webp)$/.test(block.mimeType??'') && typeof block.data==='string' &&
  block.data.length>0 && block.data.length<=28*1024*1024 ?
    [{type:'image',mimeType:block.mimeType,detailRef:'durable-'+entryId+'-'+modelIndex+':'+index,...(toolCallId?{toolCallId}:{})}] : []);
export const uiContent = message => (message.content ?? []).filter(block => ['text', 'thinking', 'toolCall'].includes(block.type)).map(block => block.type === 'toolCall' ?
  { type: 'toolCall', toolCallId: block.id, toolName: block.name, input: JSON.stringify(block.arguments), status: 'running' } :
  { type: block.type, text: block.type === 'thinking' ? block.thinking : block.text });

/** Read the transcript, not the compacted model context. Entry IDs remain stable after reopening. */
export function projectEntries(entries) {
  const messages = [], calls = new Map(); let runId = 'durable-history';
  for (const entry of entries) {
    const artifact = projectArtifact(entry, runId);
    if (artifact) messages.push(artifact);
    if (!['pi.user', 'pi.assistant', 'pi.tool-result'].includes(entry.kind)) continue;
    for (const [index, message] of (entry.model ?? []).entries()) {
      if (message.role === 'user') runId = 'durable-run-' + entry.id;
      if (message.role === 'toolResult') {
        const owner = calls.get(message.toolCallId);
        if (owner) {
          owner.block.output = plain(message.content).slice(-16000); owner.block.status = message.isError ? 'failed' : 'completed';
          owner.content.push(...imageRefs(message.content,entry.id,index,message.toolCallId));
          owner.content.splice(1024);
        }
        continue;
      }
      if (!['user', 'assistant'].includes(message.role)) continue;
      const content = Array.isArray(message.content) ? uiContent(message) : [{ type: 'text', text: message.content }];
      for (const block of content) if (block.type === 'toolCall') calls.set(block.toolCallId, {block,content});
      // Empty failed/aborted responses still belong to their user turn. Dropping
      // them leaves only the session-level error after reopening the conversation.
      const terminal = message.role === 'assistant' && ['error', 'aborted'].includes(message.stopReason);
      if (!plain(message.content) && !content.length && !terminal) continue;
      messages.push({ id: 'durable-entry-' + entry.id + '-' + index, piEntryId: String(entry.id), role: message.role,
        runId, text: plain(message.content), content, createdAt: new Date(message.timestamp ?? 0).toISOString(),
        status: message.stopReason === 'error' ? 'failed' : message.stopReason === 'aborted' ? 'interrupted' : 'completed',
        error: message.stopReason === 'aborted' ? undefined : message.errorMessage });
    }
  }
  for (const message of messages) for (const block of message.content) if (block.type === 'toolCall' && block.status === 'running') block.status = 'interrupted';
  return messages;
}
