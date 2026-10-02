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
  const blocks = message.content ?? (message.role === 'assistant' ? [] : [{ type: 'text', text: message.text } as AgentContentBlock]);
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
    blocks.slice(0, count).forEach((block: AgentContentBlock) => {
      const blockIndex = message.content!.indexOf(block);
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

/** Empty streaming assistant entries never reach ArkUI, so they cannot reserve inter-message spacing. */
export function conversationDisplayMessages(messages: ChatMessage[], running: boolean = false,
  activeRunId?: string): ConversationDisplayMessage[] {
  const result: ConversationDisplayMessage[] = [];
  let activeTail = messages.length - 1;
  if (activeRunId) {
    while (activeTail >= 0 && messages[activeTail].runId !== activeRunId) activeTail -= 1;
  }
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
    // A stale replay or a separate run without a user bubble must never absorb another
    // run's answer. Queued user messages still delimit separate turns within one run.
    while (end < messages.length && messages[end].role === 'assistant' && messages[end].runId === message.runId) end += 1;
    appendAssistantTurn(result, messages.slice(index, end), anchorId || message.id,
      running && index <= activeTail && activeTail < end);
    index = end;
    if (index < messages.length && messages[index].role === 'assistant') anchorId = messages[index].id;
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

export interface ProcessFileChange { path: string; label: string; blockIds: string[]; }

/** Confirmed tool changes, not a Git working-tree diff. Compute only when message content changes. */
export function processFileChanges(items: ConversationProcessItem[]): ProcessFileChange[] {
  const files = new Map<string, ProcessFileChange>();
  const seen = new Set<string>();
  items.forEach((item: ConversationProcessItem) => {
    const diff = item.block.diff;
    if (item.block.type !== 'toolCall' || item.block.status !== 'completed' || !diff?.path ||
      (!diff.truncated && diff.added === 0 && diff.removed === 0)) return;
    if (seen.has(item.id)) return;
    seen.add(item.id);
    const existing = files.get(diff.path);
    if (existing) existing.blockIds.push(item.id);
    else files.set(diff.path, { path: diff.path, label: diff.path.split('/').filter((part: string) => !!part).pop() || diff.path, blockIds: [item.id] });
  });
  const changes = Array.from(files.values());
  const names = new Map<string, number>();
  changes.forEach((file: ProcessFileChange) => names.set(file.label, (names.get(file.label) ?? 0) + 1));
  changes.forEach((file: ProcessFileChange) => { if ((names.get(file.label) ?? 0) > 1) file.label = file.path; });
  return changes;
}

export function processSummary(items: ConversationProcessItem[], running: boolean, changedFiles: number = processFileChanges(items).length): string {
  const tools = items.filter((item: ConversationProcessItem) => item.block.type === 'toolCall');
  const failed = tools.some((item: ConversationProcessItem) => item.block.status === 'failed');
  const interrupted = tools.some((item: ConversationProcessItem) => item.block.status === 'interrupted');
  const prefix = running ? '正在处理' : changedFiles > 0 ? '修改了 ' + changedFiles + ' 个文件' : '执行过程';
  const status = failed ? ' · 有失败' : interrupted ? ' · 已中断' : '';
  return prefix + status + (tools.length > 0 ? ' · ' + tools.length + ' 次调用' : ' · 思考与分析');
}
