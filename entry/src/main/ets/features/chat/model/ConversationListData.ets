import { parseMarkdown } from '../../../vendor/chat-markdown/index';
import { ChatMessageState, ChatContentBlockState, MarkdownBlockState, updateMarkdownBlocks } from './MarkdownPresentation';

@Observed
export class ConversationListRow {
  id: string;
  messageId: string;
  kind: string;
  message: ChatMessageState;
  content?: ChatContentBlockState;
  markdown?: MarkdownBlockState;
  text: string = '';
  inset: boolean = false;
  constructor(id: string, kind: string, message: ChatMessageState) {
    this.id = id; this.kind = kind; this.message = message; this.messageId = message.id;
  }
}

class ParsedContent {
  source: string = '';
  blocks: MarkdownBlockState[] = [];
}

/** A flat, stable list: even a single multi-page reply only mounts its visible Markdown blocks. */
export class ConversationListData implements IDataSource {
  private rows: ConversationListRow[] = [];
  private listeners: DataChangeListener[] = [];
  private taskId: string = '';
  private parsed: Map<string, ParsedContent> = new Map<string, ParsedContent>();
  private rowIndexes: Map<string, number> = new Map<string, number>();
  private messageIndexes: Map<string, number> = new Map<string, number>();
  private heights: Map<string, number> = new Map<string, number>();
  private totalHeight: number = 0;
  totalCount(): number { return this.rows.length; }
  getData(index: number): ConversationListRow { return this.rows[index]; }
  indexOf(id: string): number { return this.rowIndexes.get(id) ?? -1; }
  messageIndex(id: string): number { return this.messageIndexes.get(id) ?? -1; }
  estimatedHeight(): number { return this.totalHeight; }
  registerDataChangeListener(listener: DataChangeListener): void {
    if (!this.listeners.includes(listener)) this.listeners.push(listener);
  }
  unregisterDataChangeListener(listener: DataChangeListener): void {
    const index = this.listeners.indexOf(listener); if (index >= 0) this.listeners.splice(index, 1);
  }
  measure(id: string, height: number): void {
    const index = this.indexOf(id);
    if (index < 0 || !Number.isFinite(height) || height <= 0) return;
    this.totalHeight += height - (this.heights.get(id) ?? this.estimate(this.rows[index]));
    this.heights.set(id, height);
  }
  private estimate(row: ConversationListRow): number {
    if (row.kind === 'header') return 24;
    if (row.kind === 'markdown') {
      if (row.markdown?.kind === 'code') return 66 + row.markdown.code.split('\n').length * 19;
      if (row.markdown?.kind === 'table') return 40 * row.markdown.rows.length;
      return row.markdown?.kind === 'heading' ? 36 : 32;
    }
    return 54;
  }
  private markdown(content: ChatContentBlockState, active: Set<string>): MarkdownBlockState[] {
    active.add(content.id);
    let parsed = this.parsed.get(content.id);
    if (!parsed) { parsed = new ParsedContent(); this.parsed.set(content.id, parsed); }
    if (parsed.source !== content.text) {
      parsed.blocks = updateMarkdownBlocks(parsed.blocks, parseMarkdown(content.text));
      parsed.source = content.text;
    }
    return parsed.blocks;
  }
  update(taskId: string, messages: ChatMessageState[]): void {
    const switched = taskId !== this.taskId;
    if (switched) { this.parsed.clear(); this.heights.clear(); }
    const existing = new Map<string, ConversationListRow>();
    if (!switched) this.rows.forEach((row: ConversationListRow) => existing.set(row.id, row));
    const next: ConversationListRow[] = [];
    const active = new Set<string>();
    const add = (id: string, kind: string, message: ChatMessageState, content?: ChatContentBlockState,
      markdown?: MarkdownBlockState, inset: boolean = false, text: string = ''): void => {
      const key = taskId + ':' + id;
      const row = existing.get(key) ?? new ConversationListRow(key, kind, message);
      row.kind = kind; row.message = message; row.content = content; row.markdown = markdown;
      row.inset = inset; row.text = text;
      next.push(row);
    };
    const addMarkdown = (message: ChatMessageState, content: ChatContentBlockState, inset: boolean): void => {
      this.markdown(content, active).forEach((block: MarkdownBlockState) => {
        add(content.id + ':md:' + block.id, 'markdown', message, content, block, inset);
      });
    };
    const addContent = (message: ChatMessageState, content: ChatContentBlockState, inset: boolean): void => {
      if (content.type === 'text' && content.status !== 'failed') {
        addMarkdown(message, content, inset);
      } else {
        add(content.id + ':content', 'content', message, content, undefined, inset);
        if (content.expanded && content.type === 'thinking') addMarkdown(message, content, inset);
        if (content.expanded && content.type === 'toolCall') {
          if (content.input) add(content.id + ':input', 'toolText', message, content, undefined, inset, '输入\n' + content.input);
          if (content.output) add(content.id + ':output', 'toolText', message, content, undefined, inset, '输出预览\n' + content.output);
          else if (content.status !== 'running') add(content.id + ':empty', 'toolText', message, content, undefined, inset, '没有文本输出');
        }
      }
    };
    messages.forEach((message: ChatMessageState) => {
      if (message.kind === 'process') {
        add(message.id + ':process', 'process', message);
        if (message.expanded) message.items.forEach((content: ChatContentBlockState) => addContent(message, content, true));
      } else if (message.role !== 'assistant') {
        add(message.id + ':message', 'message', message);
      } else if (message.blocks.length > 0 || message.error) {
        add(message.id + ':header', 'header', message);
        message.blocks.forEach((content: ChatContentBlockState) => addContent(message, content, false));
        if (message.error) add(message.id + ':error', 'error', message, undefined, undefined, false, message.error);
      }
    });
    // Keep collapsed blocks cached, but release content from deleted messages and previous tasks.
    messages.forEach((message: ChatMessageState) => {
      message.blocks.forEach((block: ChatContentBlockState) => active.add(block.id));
      message.items.forEach((block: ChatContentBlockState) => active.add(block.id));
    });
    this.parsed.forEach((_value: ParsedContent, key: string) => { if (!active.has(key)) this.parsed.delete(key); });
    let prefix = 0;
    while (prefix < this.rows.length && prefix < next.length && this.rows[prefix].id === next[prefix].id) prefix++;
    let suffix = 0;
    while (suffix < this.rows.length - prefix && suffix < next.length - prefix &&
      this.rows[this.rows.length - 1 - suffix].id === next[next.length - 1 - suffix].id) suffix++;
    const removed = this.rows.length - prefix - suffix;
    const added = next.length - prefix - suffix;
    this.taskId = taskId;
    if (switched) {
      this.rows = next; this.reindex();
      this.listeners.forEach((listener: DataChangeListener) => listener.onDataReloaded());
    } else {
      if (removed > 0) {
        this.rows.splice(prefix, removed);
        this.listeners.forEach((listener: DataChangeListener) => listener.onDatasetChange([
          { type: DataOperationType.DELETE, index: prefix, count: removed }
        ]));
      }
      if (added > 0) {
        this.rows.splice(prefix, 0, ...next.slice(prefix, prefix + added));
        this.listeners.forEach((listener: DataChangeListener) => listener.onDatasetChange([
          { type: DataOperationType.ADD, index: prefix, count: added }
        ]));
      }
      this.rows = next; this.reindex();
    }
  }
  private reindex(): void {
    this.rowIndexes.clear(); this.messageIndexes.clear(); this.totalHeight = 0;
    this.rows.forEach((row: ConversationListRow, index: number) => {
      this.rowIndexes.set(row.id, index);
      if (!this.messageIndexes.has(row.messageId)) this.messageIndexes.set(row.messageId, index);
      this.totalHeight += this.heights.get(row.id) ?? this.estimate(row);
    });
    this.heights.forEach((_height: number, id: string) => { if (!this.rowIndexes.has(id)) this.heights.delete(id); });
  }
}
