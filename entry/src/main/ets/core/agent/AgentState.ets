import { AgentEvent, AgentSnapshot, AgentMessage, AgentContentBlock, AgentMessageStatus } from './AgentProtocol';

export function validAgentContent(content: AgentContentBlock[] | undefined): boolean {
  if (content === undefined) return true;
  if (!Array.isArray(content) || content.length > 1024) return false;
  const tools = new Set<string>();
  return content.every((block: AgentContentBlock): boolean => {
    if (!block || typeof block !== 'object' || Array.isArray(block) ||
      !['text', 'thinking', 'toolCall', 'image'].includes(block.type) ||
      (block.text !== undefined && typeof block.text !== 'string') ||
      (block.input !== undefined && typeof block.input !== 'string') ||
      (block.output !== undefined && typeof block.output !== 'string') ||
      (block.toolCallId !== undefined && typeof block.toolCallId !== 'string') ||
      (block.toolName !== undefined && typeof block.toolName !== 'string') ||
      (block.mimeType !== undefined && typeof block.mimeType !== 'string') ||
      (block.data !== undefined && typeof block.data !== 'string') ||
      (block.status !== undefined && !['running', 'completed', 'failed', 'interrupted'].includes(block.status))) return false;
    if (block.type === 'text' || block.type === 'thinking') return typeof block.text === 'string';
    if (block.type === 'image') return typeof block.mimeType === 'string' && !!block.mimeType && typeof block.data === 'string';
    if (typeof block.toolCallId !== 'string' || !block.toolCallId || tools.has(block.toolCallId)) return false;
    tools.add(block.toolCallId); return true;
  });
}

export function validAgentMessageStatus(status: AgentMessageStatus | undefined): boolean {
  return status === undefined || ['streaming', 'completed', 'failed', 'interrupted'].includes(status);
}

export function validAgentMessage(message: AgentMessage): boolean {
  return !!message && typeof message.id === 'string' && !!message.id && typeof message.text === 'string' &&
    typeof message.runId === 'string' && !!message.runId && (message.role === 'user' || message.role === 'assistant') &&
    typeof message.createdAt === 'string' && validAgentContent(message.content) && validAgentMessageStatus(message.status) &&
    (message.error === undefined || typeof message.error === 'string');
}

export function copyAgentContent(content: AgentContentBlock[] | undefined): AgentContentBlock[] | undefined {
  return content?.map((block: AgentContentBlock): AgentContentBlock => {
    return { type: block.type, text: block.text, toolCallId: block.toolCallId, toolName: block.toolName,
      input: block.input, output: block.output, status: block.status, mimeType: block.mimeType, data: block.data };
  });
}

function visibleMessage(message: AgentMessage): boolean {
  return !!message.text.trim() || !!message.error || !!message.content?.some((block: AgentContentBlock): boolean =>
    block.type === 'toolCall' || (block.type === 'image' && !!block.data) || !!block.text?.trim());
}

function textContent(content: AgentContentBlock[]): string {
  return content.filter((block: AgentContentBlock) => block.type === 'text').map((block: AgentContentBlock) => block.text ?? '').join('\n');
}

function toolBlock(messages: AgentMessage[], runId: string, id: string): AgentContentBlock | undefined {
  for (let index = 0; index < messages.length; index += 1) {
    const message = messages[index];
    if (message.runId !== runId) continue;
    const block = message.content?.find((item: AgentContentBlock) => item.type === 'toolCall' && item.toolCallId === id);
    if (block) return block;
  }
  return undefined;
}

function completedContent(messages: AgentMessage[], message: AgentMessage, content: AgentContentBlock[]): AgentContentBlock[] {
  const copied = copyAgentContent(content) ?? [];
  copied.forEach((block: AgentContentBlock): void => {
    if (block.type !== 'toolCall') return;
    const previous = toolBlock(messages, message.runId, block.toolCallId ?? '');
    block.input = inputPreview(block.input ?? previous?.input);
    if (previous) {
      block.output = previous.output ?? block.output;
      block.input = block.input ?? previous.input;
      if (previous.status && previous.status !== 'running') block.status = previous.status;
      else block.status = block.status ?? previous.status ?? 'running';
    } else block.status = block.status ?? 'running';
  });
  const toolIds = copied.filter((block: AgentContentBlock) => block.type === 'toolCall').map((block: AgentContentBlock) => block.toolCallId);
  message.content?.forEach((block: AgentContentBlock): void => {
    if (block.type === 'toolCall' && !toolIds.includes(block.toolCallId)) copied.push(block);
  });
  return copied;
}

function inputPreview(input: Object | undefined): string {
  const value = typeof input === 'string' ? input : JSON.stringify(input ?? {});
  return value.length > 8000 ? value.slice(0, 8000) + '\n…' : value;
}

function contentIndex(content: AgentContentBlock[], type: 'text' | 'thinking'): number {
  for (let index = content.length - 1; index >= 0; index -= 1) if (content[index].type === type) return index;
  return 0;
}

function settleRun(messages: AgentMessage[], runId: string, status: AgentMessageStatus, error?: string): void {
  messages.forEach((message: AgentMessage): void => {
    if (message.role !== 'assistant' || message.runId !== runId) return;
    if (!message.status || message.status === 'streaming') {
      message.status = status;
      if (error) message.error = error;
    }
    message.content?.forEach((block: AgentContentBlock): void => {
      if (block.type === 'toolCall' && (!block.status || block.status === 'running'))
        block.status = status === 'failed' ? 'failed' : 'interrupted';
    });
  });
  for (let index = messages.length - 1; index >= 0; index -= 1) {
    if (messages[index].role === 'assistant' && !visibleMessage(messages[index])) messages.splice(index, 1);
  }
}

export function applyAgentEvent(previous: AgentSnapshot, event: AgentEvent): AgentSnapshot {
  if (event.sessionId !== previous.sessionId || event.seq <= previous.latestSeq) return previous;
  if (!Number.isSafeInteger(event.seq) || event.seq !== previous.latestSeq + 1) throw new Error('远端事件存在缺口，需要重新同步');
  if (!event.data || typeof event.data !== 'object' || Array.isArray(event.data)) throw new Error('远端事件内容无效，需要重新同步');
  const runEvent = event.type.startsWith('run.') || event.type.startsWith('message.') || event.type.startsWith('tool.');
  if (runEvent && (typeof event.runId !== 'string' || !event.runId ||
    (event.type === 'run.started' ? previous.activeRunId !== null : previous.activeRunId !== event.runId))) {
    throw new Error('远端运行标识不一致，需要重新同步');
  }
  const messages = previous.messages.map((message: AgentMessage): AgentMessage => {
    return { id: message.id, role: message.role, text: message.text, runId: message.runId, createdAt: message.createdAt,
      content: copyAgentContent(message.content), status: message.status, error: message.error };
  });
  const next: AgentSnapshot = { sessionId: previous.sessionId, cwd: previous.cwd, projectId: previous.projectId,
    title: previous.title, status: previous.status, activeRunId: previous.activeRunId,
    latestSeq: event.seq, updatedAt: event.time, messages, lastError: previous.lastError };
  const data = event.data;
  if (event.type === 'run.started') {
    if (typeof data.prompt !== 'string') throw new Error('远端任务内容无效，需要重新同步');
    next.status = 'running'; next.activeRunId = event.runId; next.lastError = undefined;
    const id = 'user-' + event.runId;
    if (!messages.some((item: AgentMessage) => item.id === id))
      messages.push({ id, role: 'user', text: data.prompt, runId: event.runId ?? '', createdAt: event.time });
  } else if (event.type === 'message.delta' || event.type === 'message.completed') {
    if (typeof data.messageId !== 'string' || !data.messageId ||
      (event.type === 'message.delta' ? typeof data.delta !== 'string' : typeof data.text !== 'string') ||
      !validAgentContent(data.content) || !validAgentMessageStatus(data.status) ||
      (data.error !== undefined && typeof data.error !== 'string') ||
      (data.contentIndex !== undefined && (!Number.isInteger(data.contentIndex) || data.contentIndex < 0 || data.contentIndex >= 1024)) ||
      (data.contentType !== undefined && data.contentType !== 'text' && data.contentType !== 'thinking')) {
      throw new Error('远端消息内容无效，需要重新同步');
    }
    if (event.type === 'message.delta' && !data.delta) return next;
    let message = messages.find((item: AgentMessage) => item.id === data.messageId);
    if (message && (message.runId !== event.runId || message.role !== 'assistant')) throw new Error('远端消息标识冲突，需要重新同步');
    if (!message) {
      message = { id: data.messageId, role: 'assistant', text: '', runId: event.runId ?? '', createdAt: event.time };
      messages.push(message);
    }
    if (event.type === 'message.delta') {
      message.status = 'streaming';
      if (data.contentIndex !== undefined || data.contentType !== undefined || message.content) {
        const type = data.contentType ?? 'text';
        const content = message.content ?? (message.text ? [{ type: 'text', text: message.text } as AgentContentBlock] : []);
        const index = data.contentIndex ?? contentIndex(content, type);
        while (content.length <= index) content.push({ type: 'text', text: '' });
        const previousBlock = content[index];
        if (previousBlock.type !== type && (previousBlock.type !== 'text' || !!previousBlock.text))
          throw new Error('远端消息块标识冲突，需要重新同步');
        content[index] = { type, text: (previousBlock.text ?? '') + (data.delta ?? '') };
        message.content = content; message.text = textContent(content);
      } else message.text += data.delta ?? '';
    } else {
      if (data.content !== undefined) {
        message.content = completedContent(messages, message, data.content.length === 0 && data.text ?
          [{ type: 'text', text: data.text }] : data.content);
        // A tool result may arrive before its assistant message is replayed. Adopt it once.
        const adopted: string[] = [];
        const adoptedRunId = message.runId;
        message.content.forEach((block: AgentContentBlock): void => {
          if (block.type !== 'toolCall') return;
          adopted.push('tool-' + adoptedRunId + '-' + block.toolCallId);
          adopted.push('tool-' + block.toolCallId);
        });
        for (let index = messages.length - 1; index >= 0; index -= 1) {
          if (messages[index] !== message && messages[index].runId === message.runId && adopted.includes(messages[index].id))
            messages.splice(index, 1);
        }
        message.text = textContent(message.content);
      } else {
        message.text = data.text ?? '';
        if (message.content) message.content = [{ type: 'text', text: message.text } as AgentContentBlock]
          .concat(message.content.filter((block: AgentContentBlock) => block.type !== 'text'));
      }
      message.status = data.status === 'failed' || data.status === 'interrupted' ? data.status : data.error ? 'failed' : 'completed';
      message.error = data.error;
      if (!visibleMessage(message)) messages.splice(messages.indexOf(message), 1);
    }
  } else if (event.type === 'tool.started' || event.type === 'tool.output' || event.type === 'tool.completed') {
    if (typeof data.toolCallId !== 'string' || !data.toolCallId || (data.toolName !== undefined && typeof data.toolName !== 'string') ||
      (data.text !== undefined && typeof data.text !== 'string') || (data.isError !== undefined && typeof data.isError !== 'boolean'))
      throw new Error('远端工具内容无效，需要重新同步');
    let block = toolBlock(messages, event.runId ?? '', data.toolCallId);
    if (!block) {
      block = { type: 'toolCall', toolCallId: data.toolCallId, toolName: data.toolName ?? '', status: 'running' };
      const id = 'tool-' + event.runId + '-' + data.toolCallId;
      if (messages.some((message: AgentMessage) => message.id === id)) throw new Error('远端工具标识冲突，需要重新同步');
      messages.push({ id, role: 'assistant', text: '', runId: event.runId ?? '', createdAt: event.time,
        status: 'completed', content: [block] });
    }
    if (data.toolName) block.toolName = data.toolName;
    if (event.type === 'tool.started') block.input = inputPreview(data.input);
    else block.output = (data.text ?? '').slice(-16000);
    if (event.type === 'tool.completed') block.status = data.isError ? 'failed' : 'completed';
    else if (!block.status) block.status = 'running';
  } else if (event.type === 'run.completed' || event.type === 'run.stopped') {
    settleRun(messages, event.runId ?? '', event.type === 'run.completed' ? 'completed' : 'interrupted');
    next.status = 'idle'; next.activeRunId = null;
  } else if (event.type === 'run.failed' || event.type === 'run.interrupted') {
    const status: AgentMessageStatus = event.type === 'run.failed' ? 'failed' : 'interrupted';
    settleRun(messages, event.runId ?? '', status, data.message ?? '远端执行中断');
    next.status = status; next.activeRunId = null;
    next.lastError = { code: data.code ?? 'REMOTE_ERROR', message: data.message ?? '远端执行中断' };
  }
  return next;
}
