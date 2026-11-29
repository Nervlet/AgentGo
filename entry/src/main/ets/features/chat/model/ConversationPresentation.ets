import { remoteAuthoredMessage } from '../../../core/agent/RemoteAgentMessages';
import { localized } from '../../../shared/i18n/Localization';
import { AgentContentBlock, AgentImageInput, AgentTurnChanges, AgentFileChange } from '../../../core/agent/AgentProtocol';
import { ChatMessage } from '../../../core/workspace/WorkbenchModels';
import { ATTACHMENT_MARKER } from '../../../core/workspace/TaskAttachment';

export interface ConversationProcessItem {
  id: string;
  block: AgentContentBlock;
  time: string;
}

export interface ConversationDisplayMessage extends ChatMessage {
  kind?: 'message' | 'process' | 'artifact';
  items?: ConversationProcessItem[];
  running?: boolean;
  attachments?: ConversationAttachment[];
  errorCollapsed?: boolean;
  /** Original block IDs survive movement between live progress and the final answer. */
  contentIds?: string[];
}

export interface ConversationAttachment {
  id: string;
  name: string;
  path: string;
  mimeType: string;
  source: string;
  detailRef: string;
}
interface UploadedReference { name: string; path: string; }

/** Interpret only the exact generated footer. The saved prompt and model input remain intact. */
export function userAttachmentDisplay(message: ChatMessage, content: AgentContentBlock[]): ConversationDisplayMessage {
  const images = content.filter((block: AgentContentBlock) => block.type === 'image');
  const imageCount = images.length || message.images?.length || 0;
  let text = content.filter((block: AgentContentBlock) => block.type === 'text').map((block: AgentContentBlock) => block.text ?? '').join('\n');
  if (imageCount > 0) {
    // Pi appends these coordinate hints to the prompt when it resizes vision inputs.
    const hint = /^\[Image: original [1-9][0-9]*x[1-9][0-9]*, displayed at [1-9][0-9]*x[1-9][0-9]*\. Multiply coordinates by [0-9]+\.[0-9]{2} to map to original image\.\]$/;
    const start = text.lastIndexOf('\n\n');
    const notes = text.slice(start + 2).split('\n');
    if (start >= 0 && notes.length <= imageCount && notes.every((line: string) => hint.test(line))) text = text.slice(0, start);
  }
  const references: UploadedReference[] = [];
  const marker = text.lastIndexOf(ATTACHMENT_MARKER);
  if (marker >= 0) {
    const lines = text.slice(marker + ATTACHMENT_MARKER.length).split('\n');
    if (lines.length > 0 && lines.length <= 10) {
      for (const line of lines) {
        let item: UploadedReference;
        try { item = JSON.parse(line) as UploadedReference; } catch (_) { references.length = 0; break; }
        if (!item || typeof item.name !== 'string' || !item.name || item.name.length > 255 || typeof item.path !== 'string' ||
          !item.path.startsWith('/') || /[\x00-\x1f]/.test(item.path) || JSON.stringify({ name: item.name, path: item.path } as UploadedReference) !== line) {
          references.length = 0; break;
        }
        references.push(item);
      }
    }
    if (references.length > 0) text = text.slice(0, marker);
  }
  const pictureRefs = references.filter((item: UploadedReference) => references.length === imageCount ||
    message.images?.some((image: AgentImageInput) => image.path === item.path) || /\.(png|jpe?g|webp|gif)$/i.test(item.name));
  const attached: ConversationAttachment[] = [];
  for (let index = 0; index < imageCount; index++) {
    const block = images[index];
    const input = message.images?.[index];
    const reference = pictureRefs.length === imageCount ? pictureRefs[index] : undefined;
    attached.push({ id: message.id + ':image:' + index, name: reference?.name || localized($r('app.string.chat_image_number'), index + 1),
      path: input?.path || reference?.path || '', mimeType: block?.mimeType || input?.mimeType || '',
      detailRef: block?.detailRef || '', source: block?.data ? 'data:' + block.mimeType + ';base64,' + block.data : '' });
  }
  references.filter((item: UploadedReference) => !attached.some((file: ConversationAttachment) => file.path === item.path))
    .forEach((item: UploadedReference, index: number) => attached.push({ id: message.id + ':file:' + index,
      name: item.name, path: item.path, mimeType: '', source: '', detailRef: '' }));
  return { id: message.id, role: message.role, text, time: message.time, runId: message.runId,
    piEntryId: message.piEntryId, content, status: message.status, error: message.error,
    images: message.images, attachments: attached, kind: 'message' };
}

/** Presentation follows pi-web's turn/process/final-answer separation. Source messages stay intact. */
export function visibleMessageBlocks(message: ChatMessage): AgentContentBlock[] {
  const blocks = message.content ?? (message.role === 'assistant' ? [] : [{ type: 'text', text: message.text } as AgentContentBlock]);
  return blocks.filter((block: AgentContentBlock) => {
    if (block.type === 'text' || block.type === 'thinking') return (block.text ?? '').trim().length > 0;
    if (block.type === 'toolCall') return !!(block.toolCallId || block.toolName);
    return block.type === 'image' && !!(block.data || block.detailRef) && /^image\/(png|jpeg|gif|webp)$/.test(block.mimeType ?? '');
  });
}

function displayMessage(message: ChatMessage, content: AgentContentBlock[]): ConversationDisplayMessage {
  if (message.role === 'user') return userAttachmentDisplay(message, content);
  return { id: message.id, role: message.role, text: content.filter((block: AgentContentBlock) => block.type === 'text')
    .map((block: AgentContentBlock) => block.text ?? '').join('\n'), time: message.time,
    runId: message.runId, piEntryId: message.piEntryId, content,
    contentIds: content.map((block: AgentContentBlock, index: number): string =>
      message.id + ':' + (message.content?.indexOf(block) ?? index)),
    status: message.status, error: message.error, kind: 'message' };
}

function toolImage(block: AgentContentBlock): boolean { return block.type === 'image' && !!block.toolCallId; }
function presentedImage(message: ChatMessage): AgentContentBlock | undefined {
  return message.content?.length === 1 && message.content[0].type === 'image' && message.content[0].artifactMode ?
    message.content[0] : undefined;
}

function appendAssistantTurn(result: ConversationDisplayMessage[], messages: ChatMessage[], anchorId: string,
  running: boolean, interrupted: boolean): void {
  const delivered = new Set<string>();
  const cards: ConversationDisplayMessage[] = [];
  for (const message of messages) {
    const block = presentedImage(message);
    if (!block?.detailRef || (running && block.artifactMode !== 'action') || delivered.has(block.detailRef)) continue;
    delivered.add(block.detailRef);
    const card = displayMessage(message, [block]); card.kind = 'artifact'; cards.push(card);
  }
  const visible = messages.filter((message: ChatMessage) => !presentedImage(message) &&
    (visibleMessageBlocks(message).length > 0 || !!message.error || message.status === 'interrupted'));
  if (visible.length === 0) { cards.forEach((card) => result.push(card)); return; }
  const last = visible[visible.length - 1];
  const lastBlocks = visibleMessageBlocks(last);
  let split = 0;
  lastBlocks.forEach((block: AgentContentBlock, index: number) => {
    if (block.type !== 'text' && block.type !== 'image') split = index + 1;
  });
  // Only an existing process absorbs the live candidate answer. Keep source order even when a tool image arrives late.
  if (running && (split > 0 || lastBlocks.some(toolImage) || visible.slice(0, -1).some((message: ChatMessage): boolean =>
    !!message.error || visibleMessageBlocks(message).length > 0))) split = lastBlocks.length;
  const answer = lastBlocks.slice(split).filter((block: AgentContentBlock): boolean => !toolImage(block));
  const items: ConversationProcessItem[] = [];
  visible.forEach((message: ChatMessage) => {
    const blocks = message === last ? lastBlocks : visibleMessageBlocks(message);
    blocks.forEach((block: AgentContentBlock, index: number) => {
      if (message === last && index >= split && !toolImage(block)) return;
      if (toolImage(block) && delivered.has(block.detailRef ?? '')) return;
      const blockIndex = message.content!.indexOf(block);
      items.push({ id: block.type === 'toolCall' ? (message.runId ?? anchorId) + ':tool:' + block.toolCallId :
        message.id + ':' + blockIndex, block, time: message.time });
    });
    if (message !== last && message.error) {
      items.push({ id: message.id + ':error', block: { type: 'text', text: remoteAuthoredMessage(message.error), status: 'failed' }, time: message.time });
    }
  });
  const status = running ? 'streaming' : interrupted ? 'interrupted' : last.error ? 'failed' : last.status === 'interrupted' ||
    (answer.length === 0 && items.some((item: ConversationProcessItem): boolean => item.block.status === 'interrupted')) ?
    'interrupted' : last.status ?? 'completed';
  const changes = messages.find((message: ChatMessage): boolean => !!message.turnChanges)?.turnChanges;
  if (items.length > 0 || (changes?.fileCount ?? 0) > 0) result.push({ id: 'process-' + anchorId, role: 'assistant', text: '',
    time: visible[0].time, kind: 'process', items, running, status, runId: last.runId, turnChanges: changes });
  cards.forEach((card) => result.push(card));
  if (answer.length > 0 || last.error || last.status === 'interrupted' || interrupted) {
    const shown = displayMessage(last, answer);
    if (interrupted && !last.error) shown.status = 'interrupted';
    result.push(shown);
  }
}

/** A continued turn keeps its newest attempt: earlier failed or interrupted attempts are retry debris. */
function collapseSupersededFailures(result: ConversationDisplayMessage[]): void {
  const failed = (message: ConversationDisplayMessage): boolean => message.kind === 'process'
    ? message.status === 'failed' || message.status === 'interrupted'
    : !!message.error || message.status === 'failed' || message.status === 'interrupted';
  const remove = new Set<number>();
  let turnStart = -1;
  for (let index = 0; index <= result.length; index++) {
    if (index < result.length && result[index].role !== 'user') continue;
    if (turnStart >= 0) {
      const end = index;
      let last = -1;
      let lastProcess = -1;
      let latestRun = '';
      for (let position = turnStart + 1; position < end; position++) {
        const message = result[position];
        if (message.kind === 'process' || message.role === 'assistant') {
          last = position;
          if (message.kind === 'process') lastProcess = position;
          if (message.runId) latestRun = message.runId;
        }
      }
      if (last >= 0) {
        if (!failed(result[last]) || !latestRun) {
          // A successful/running newest attempt supersedes every earlier failure. With no run
          // identity, keep the newest attempt's process and its trailing error together.
          const boundary = failed(result[last]) && !latestRun && lastProcess >= 0 ? lastProcess : last;
          for (let position = boundary - 1; position > turnStart; position--) {
            if (failed(result[position])) remove.add(position);
          }
        } else {
          // The newest attempt itself failed: keep its process and error, drop earlier runs.
          for (let position = end - 1; position > turnStart; position--) {
            const message = result[position];
            if (message.runId && message.runId !== latestRun && failed(message)) remove.add(position);
          }
        }
      }
    }
    turnStart = index;
  }
  Array.from(remove).sort((a: number, b: number): number => b - a)
    .forEach((position: number): void => { result.splice(position, 1); });
}

/** Empty streaming assistant entries never reach ArkUI, so they cannot reserve inter-message spacing. */
export function conversationDisplayMessages(messages: ChatMessage[], running: boolean = false,
  activeRunId?: string, interrupted: boolean = false): ConversationDisplayMessage[] {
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
    const active = index <= activeTail && activeTail < end;
    appendAssistantTurn(result, messages.slice(index, end), anchorId || message.id,
      running && active, !running && interrupted && active);
    index = end;
    if (index < messages.length && messages[index].role === 'assistant') anchorId = messages[index].id;
  }
  collapseSupersededFailures(result);
  let lastUser = -1;
  result.forEach((message: ConversationDisplayMessage, position: number): void => { if (message.role === 'user') lastUser = position; });
  result.forEach((message: ConversationDisplayMessage, position: number): void => {
    if (message.error) message.errorCollapsed = running || position < lastUser;
  });
  return result;
}

interface ToolPreviewInput { path?: string; file_path?: string; command?: string; pattern?: string; url?: string; }

export function toolDisplayName(name: string): string {
  if (name === 'read') return localized($r('app.string.chat_read_file'));
  if (name === 'write') return localized($r('app.string.chat_write_file'));
  if (name === 'edit') return localized($r('app.string.chat_edit_file'));
  if (name === 'bash') return localized($r('app.string.chat_run_command'));
  if (name === 'grep' || name === 'find') return localized($r('app.string.chat_search'));
  if (name === 'ls') return localized($r('app.string.chat_list_directory'));
  return name || localized($r('app.string.chat_tool_call'));
}

export function toolInputPreview(input: string): string {
  try {
    const value = JSON.parse(input) as ToolPreviewInput;
    const preview = value?.path ?? value?.file_path ?? value?.command ?? value?.pattern ?? value?.url;
    if (typeof preview === 'string') return preview.replace(/\s+/g, ' ').trim().slice(0, 180);
  } catch (_) {}
  return input.replace(/\s+/g, ' ').trim().slice(0, 180);
}

export interface ProcessFileChange extends AgentFileChange { label: string; }

/** Chat and the side panel share the same saved net change summary. */
export function processFileChanges(changes?: AgentTurnChanges): ProcessFileChange[] {
  if (changes?.state !== 'completed') return [];
  return changes.files.map((file: AgentFileChange): ProcessFileChange => ({ path: file.path, label: file.path,
    previousPath: file.previousPath, status: file.status, added: file.added, removed: file.removed, binary: file.binary }));
}

export function processSummary(items: ConversationProcessItem[], running: boolean, status: string = ''): string {
  const tools = items.filter((item: ConversationProcessItem) => item.block.type === 'toolCall');
  const failed = tools.some((item: ConversationProcessItem) => item.block.status === 'failed');
  const interrupted = tools.some((item: ConversationProcessItem) => item.block.status === 'interrupted');
  const prefix = running ? localized($r('app.string.chat_working')) : localized($r('app.string.chat_execution'));
  const outcome = !running && status === 'failed' ? localized($r('app.string.chat_failed_303')) + (interrupted ? localized($r('app.string.chat_includes_interruptions')) : '') :
    !running && status === 'interrupted' ? localized($r('app.string.chat_interrupted_305')) : failed ? localized($r('app.string.chat_includes_failures')) : interrupted ? localized($r('app.string.chat_interrupted_305')) : '';
  return prefix + outcome + (tools.length > 0 ? localized($r('app.string.chat_tool_call_count'), tools.length) :
    items.some((item: ConversationProcessItem): boolean => item.block.type === 'thinking') ? localized($r('app.string.chat_reasoning')) : localized($r('app.string.chat_progress')));
}
