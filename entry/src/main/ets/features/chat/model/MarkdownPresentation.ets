import { remoteAuthoredMessage } from '../../../core/agent/RemoteAgentMessages';
import { localizationLocale } from '../../../shared/i18n/Localization';
import { MarkdownBlock, MarkdownRun, MarkdownHighlight, MarkdownRow } from '../../../vendor/chat-markdown/index';
import { AgentContentBlock, AgentToolDiff, AgentTurnChanges } from '../../../core/agent/AgentProtocol';
import { localClockTime } from '../../../shared/model/ClockTime';
import { ConversationDisplayMessage, ConversationAttachment, ConversationProcessItem, ProcessFileChange, processFileChanges, processSummary } from './ConversationPresentation';

@Observed
export class MarkdownBlockState {
  id: string;
  kind: string = '';
  level: number = 0;
  indent: number = 0;
  quote: number = 0;
  marker: string = '';
  runs: MarkdownRun[] = [];
  code: string = '';
  language: string = '';
  highlight: MarkdownHighlight[] = [];
  rows: MarkdownRow[] = [];
  private revision: string = '';
  constructor(block: MarkdownBlock) { this.id = block.id; this.update(block); }
  update(block: MarkdownBlock): void {
    const revision = JSON.stringify(block);
    if (revision === this.revision) return;
    this.revision = revision;
    this.kind = block.kind; this.level = block.level; this.indent = block.indent;
    this.quote = block.quote; this.marker = block.marker; this.runs = block.runs;
    this.code = block.code; this.language = block.language; this.highlight = block.highlight; this.rows = block.rows;
  }
}

export function updateMarkdownBlocks(previous: MarkdownBlockState[], blocks: MarkdownBlock[]): MarkdownBlockState[] {
  const existing = new Map<string, MarkdownBlockState>();
  previous.forEach((block: MarkdownBlockState) => existing.set(block.id, block));
  return blocks.map((block: MarkdownBlock): MarkdownBlockState => {
    const retained = existing.get(block.id);
    if (retained) { retained.update(block); return retained; }
    return new MarkdownBlockState(block);
  });
}

@Observed
export class ChatContentBlockState {
  id: string;
  type: string = '';
  text: string = '';
  toolName: string = '';
  detailRef: string = '';
  input: string = '';
  output: string = '';
  status: string = '';
  imageSource: string = '';
  artifactMode: string = '';
  /** Clock time of the step itself, or of its owning message when native history has no step stamp. */
  time: string = '';
  diff?: AgentToolDiff;
  expanded: boolean = false;
  private revision: string = '';
  constructor(id: string, block: AgentContentBlock, time: string = '') { this.id = id; this.update(block, time); }
  update(block: AgentContentBlock, time: string = ''): void {
    const revision = JSON.stringify(block) + '|' + time + '|' + localizationLocale();
    if (revision === this.revision) return;
    this.revision = revision;
    this.detailRef = block.detailRef ?? ''; this.artifactMode = block.artifactMode ?? '';
    this.type = block.type; this.text = block.text ?? ''; this.toolName = block.toolName ?? '';
    this.diff = block.diff;
    this.input = block.input ?? ''; this.output = block.output ?? ''; this.status = block.status ?? '';
    this.time = block.startedAt ? localClockTime(block.startedAt) : time;
    this.imageSource = block.type === 'image' && block.data ? 'data:' + block.mimeType + ';base64,' + block.data : '';
  }
}

function updateContentBlocks(previous: ChatContentBlockState[], items: ConversationProcessItem[]): ChatContentBlockState[] {
  const existing = new Map<string, ChatContentBlockState>();
  previous.forEach((item: ChatContentBlockState) => existing.set(item.id, item));
  return items.map((item: ConversationProcessItem): ChatContentBlockState => {
    const retained = existing.get(item.id);
    if (retained) { retained.update(item.block, item.time); return retained; }
    return new ChatContentBlockState(item.id, item.block, item.time);
  });
}

@Observed
export class ChatMessageState {
  id: string;
  role: string;
  text: string;
  time: string;
  piEntryId: string = '';
  kind: string = 'message';
  error: string = '';
  errorCollapsed: boolean = false;
  errorExpanded: boolean = false;
  status: string = '';
  running: boolean = false;
  summary: string = '';
  changedFiles: ProcessFileChange[] = [];
  turnId: string = '';
  changeCount: number = 0;
  filesLoaded: boolean = false;
  filesLoading: boolean = false;
  filesError: string = '';
  filesExpanded: boolean = false;
  expanded: boolean = false;
  blocks: ChatContentBlockState[] = [];
  attachments: ConversationAttachment[] = [];
  items: ChatContentBlockState[] = [];
  private revision: string = '';
  private language: string = '';
  constructor(message: ConversationDisplayMessage) {
    this.id = message.id; this.role = message.role; this.text = message.text; this.time = message.time;
    this.update(message);
  }
  matches(message: ConversationDisplayMessage): boolean {
    return this.language === localizationLocale() && this.revision === JSON.stringify(message);
  }
  update(message: ConversationDisplayMessage): void {
    if (this.matches(message)) return;
    this.revision = JSON.stringify(message);
    this.language = localizationLocale();
    this.role = message.role; this.text = message.text; this.time = message.time;
    this.attachments = message.attachments ?? [];
    this.piEntryId = message.piEntryId ?? '';
    this.kind = message.kind ?? 'message'; this.error = remoteAuthoredMessage(message.error ?? ''); this.status = message.status ?? '';
    this.errorCollapsed = message.errorCollapsed ?? false;
    this.running = message.running ?? false;
    const items = message.items ?? [];
    const turnId = message.turnChanges?.turnId ?? '';
    if (this.turnId !== turnId) { this.changedFiles = []; this.filesLoaded = false; this.filesLoading = false; this.filesError = ''; }
    this.turnId = turnId; this.changeCount = message.turnChanges?.fileCount ?? 0;
    this.summary = this.kind === 'process' ? processSummary(items, this.running, this.status) : '';
    this.items = updateContentBlocks(this.items, items);
    const content: AgentContentBlock[] = message.kind === 'process' ? [] : message.content ?? [];
    this.blocks = updateContentBlocks(this.blocks, content.map((block: AgentContentBlock, index: number): ConversationProcessItem => {
      return { id: message.contentIds?.[index] ?? message.id + ':' + index, block, time: message.time };
    }));
  }
  loadFileChanges(changes: AgentTurnChanges): void {
    if (changes.turnId !== this.turnId) return;
    this.changedFiles = processFileChanges(changes); this.filesLoaded = true; this.filesError = '';
  }
}

/** Copy original answer Markdown, never rendered fragments, process details or error notices. */
export function assistantReplyText(message: ChatMessageState): string {
  if (message.role !== 'assistant' || message.kind === 'process') return '';
  return message.blocks.filter((block: ChatContentBlockState) => block.type === 'text' && block.status !== 'failed')
    .map((block: ChatContentBlockState) => block.text).join('\n');
}

export function updateChatMessages(previous: ChatMessageState[], messages: ConversationDisplayMessage[]): ChatMessageState[] {
  const existing = new Map<string, ChatMessageState>();
  previous.forEach((message: ChatMessageState) => existing.set(message.id, message));
  return messages.map((message: ConversationDisplayMessage): ChatMessageState => {
    const retained = existing.get(message.id);
    if (retained) {
      retained.update(message);
      return retained;
    }
    return new ChatMessageState(message);
  });
}
