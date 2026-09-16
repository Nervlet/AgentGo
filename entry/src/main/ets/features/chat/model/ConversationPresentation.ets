import { AgentContentBlock } from '../../../core/agent/AgentProtocol';
import { ChatMessage } from '../../../core/workspace/WorkbenchModels';

export interface ConversationProcessItem {
  id: string;
  block: AgentContentBlock;
  time: string;
}

export interface ConversationDisplayMessage extends ChatMessage {
  kind?: 'message' | 'process';
  items?: ConversationProcessItem[];
  running?: boolean;
}

/** Presentation follows pi-web's turn/process/final-answer separation. Source messages stay intact. */
export function visibleMessageBlocks(message: ChatMessage): AgentContentBlock[] {
  const blocks = message.content?.length ? message.content : [{ type: 'text', text: message.text } as AgentContentBlock];
  return blocks.filter((block: AgentContentBlock) => {
    if (block.type === 'text' || block.type === 'thinking') return (block.text ?? '').trim().length > 0;
    if (block.type === 'toolCall') return !!(block.toolCallId || block.toolName);
    return block.type === 'image' && !!block.data && /^image\/(png|jpeg|gif|webp)$/.test(block.mimeType ?? '');
  });
}

function displayMessage(message: ChatMessage, content: AgentContentBlock[]): ConversationDisplayMessage {
  return { id: message.id, role: message.role, text: content.filter((block: AgentContentBlock) => block.type === 'text')
    .map((block: AgentContentBlock) => block.text ?? '').join('\n'), time: message.time,
    runId: message.runId, piEntryId: message.piEntryId, content, status: message.status, error: message.error, kind: 'message' };
}

function appendAssistantTurn(result: ConversationDisplayMessage[], messages: ChatMessage[], anchorId: string,
  running: boolean): void {
  const visible = messages.filter((message: ChatMessage) => visibleMessageBlocks(message).length > 0 || !!message.error);
  if (visible.length === 0) return;
  const last = visible[visible.length - 1];
  const lastBlocks = visibleMessageBlocks(last);
  let split = 0;
  lastBlocks.forEach((block: AgentContentBlock, index: number) => {
    if (block.type !== 'text' && block.type !== 'image') split = index + 1;
  });
  const answer = lastBlocks.slice(split);
  const items: ConversationProcessItem[] = [];
  visible.forEach((message: ChatMessage) => {
    const blocks = visibleMessageBlocks(message);
    const count = message === last ? split : blocks.length;
    blocks.slice(0, count).forEach((block: AgentContentBlock, index: number) => {
      const blockIndex = message.content?.length ? message.content.indexOf(block) : index;
      items.push({ id: block.type === 'toolCall' ? (message.runId ?? anchorId) + ':tool:' + block.toolCallId :
        message.id + ':' + blockIndex, block, time: message.time });
    });
    if (message !== last && message.error) {
      items.push({ id: message.id + ':error', block: { type: 'text', text: message.error, status: 'failed' }, time: message.time });
    }
  });
  if (items.length > 0) result.push({ id: 'process-' + anchorId, role: 'assistant', text: '',
    time: visible[0].time, kind: 'process', items, running, runId: last.runId });
  if (answer.length > 0 || last.error) result.push(displayMessage(last, answer));
}

/** Empty legacy assistant entries never reach ArkUI, so they cannot reserve inter-message spacing. */
export function conversationDisplayMessages(messages: ChatMessage[], running: boolean = false): ConversationDisplayMessage[] {
  const result: ConversationDisplayMessage[] = [];
  let index = 0;
  let anchorId = messages[0]?.id ?? '';
  while (index < messages.length) {
    const message = messages[index];
    if (message.role !== 'assistant') {
      anchorId = message.id;
      if (message.role === 'user' || message.text.trim() || message.error || visibleMessageBlocks(message).length > 0)
        result.push(displayMessage(message, visibleMessageBlocks(message)));
      index += 1;
      continue;
    }
    let end = index + 1;
    while (end < messages.length && messages[end].role === 'assistant') end += 1;
    appendAssistantTurn(result, messages.slice(index, end), anchorId || message.id, running && end === messages.length);
    index = end;
  }
  return result;
}

interface ToolPreviewInput { path?: string; file_path?: string; command?: string; pattern?: string; url?: string; }

export function toolDisplayName(name: string): string {
  if (name === 'read') return '读取文件';
  if (name === 'write') return '写入文件';
  if (name === 'edit') return '编辑文件';
  if (name === 'bash') return '运行命令';
  if (name === 'grep' || name === 'find') return '搜索';
  if (name === 'ls') return '列出目录';
  return name || '工具调用';
}

export function toolInputPreview(input: string): string {
  try {
    const value = JSON.parse(input) as ToolPreviewInput;
    const preview = value?.path ?? value?.file_path ?? value?.command ?? value?.pattern ?? value?.url;
    if (typeof preview === 'string') return preview.replace(/\s+/g, ' ').trim().slice(0, 180);
  } catch (_) {}
  return input.replace(/\s+/g, ' ').trim().slice(0, 180);
}

export function processSummary(items: ConversationProcessItem[], running: boolean): string {
  const tools = items.filter((item: ConversationProcessItem) => item.block.type === 'toolCall');
  const failed = tools.some((item: ConversationProcessItem) => item.block.status === 'failed');
  const interrupted = tools.some((item: ConversationProcessItem) => item.block.status === 'interrupted');
  const prefix = running ? '正在处理' : failed ? '执行过程 · 有失败' : interrupted ? '执行过程 · 已中断' : '执行过程';
  return prefix + (tools.length > 0 ? ' · ' + tools.length + ' 次工具调用' : ' · 思考与分析');
}
