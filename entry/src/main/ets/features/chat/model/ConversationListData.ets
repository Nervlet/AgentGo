import { localized, localizationLocale } from '../../../shared/i18n/Localization';
import { ToolDiffChunk, ToolDiffPresentation, presentToolDiff, toolDiffNotice } from './ToolDiffPresentation';
import { parseMarkdown } from '../../../vendor/chat-markdown/index';
import { ChatMessageState, ChatContentBlockState, MarkdownBlockState, updateMarkdownBlocks, assistantReplyText } from './MarkdownPresentation';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { ProcessFileChange } from './ConversationPresentation';

@Observed
export class ConversationListRow {
  id: string;
  messageId: string;
  kind: string;
  message: ChatMessageState;
  content?: ChatContentBlockState;
  markdown?: MarkdownBlockState;
  diff?: ToolDiffChunk;
  changedFile?: ProcessFileChange;
  text: string = '';
  inset: boolean = false;
  linkedStep: boolean = false;
  constructor(id: string, kind: string, message: ChatMessageState) {
    this.id = id; this.kind = kind; this.message = message; this.messageId = message.id;
  }
}

class ParsedToolDiff {
  language: string = '';
  source: string = '';
  truncated: boolean = false;
  presentation: ToolDiffPresentation = { chunks: [], truncated: false, parsed: false };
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
  private diffs: Map<string, ParsedToolDiff> = new Map<string, ParsedToolDiff>();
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
    if (row.kind === 'header') return ComponentMetrics.lineBody + ComponentMetrics.spaceSm;
    if (row.kind === 'process' || row.kind === 'changedFiles') return ComponentMetrics.touchSize;
    if (row.kind === 'replyActions') return ComponentMetrics.touchSize + 5;
    if (row.kind === 'toolDiff' && row.diff) return 37 + row.diff.lines.length * 22;
    if (row.kind === 'toolNote') return 32;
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
  private diff(content: ChatContentBlockState): ToolDiffPresentation {
    let parsed = this.diffs.get(content.id);
    if (!parsed) { parsed = new ParsedToolDiff(); this.diffs.set(content.id, parsed); }
    if (content.diff && (parsed.source !== content.diff.patch || parsed.truncated !== content.diff.truncated || parsed.language !== localizationLocale())) {
      parsed.source = content.diff.patch; parsed.truncated = content.diff.truncated;
      parsed.language = localizationLocale();
      parsed.presentation = presentToolDiff(content.diff, content.id + ':');
    }
    return parsed.presentation;
  }
  update(taskId: string, messages: ChatMessageState[], recoveryMessageId: string = ''): void {
    const switched = taskId !== this.taskId;
    if (switched) { this.parsed.clear(); this.diffs.clear(); this.heights.clear(); }
    const existing = new Map<string, ConversationListRow>();
    if (!switched) this.rows.forEach((row: ConversationListRow) => existing.set(row.id, row));
    const next: ConversationListRow[] = [];
    const active = new Set<string>();
    const add = (id: string, kind: string, message: ChatMessageState, content?: ChatContentBlockState,
      markdown?: MarkdownBlockState, inset: boolean = false, text: string = '', diff?: ToolDiffChunk): void => {
      const key = taskId + ':' + id;
      const row = existing.get(key) ?? new ConversationListRow(key, kind, message);
      row.kind = kind; row.message = message; row.messageId = message.id; row.content = content; row.markdown = markdown;
      row.inset = inset; row.text = text; row.diff = diff;
      // Only join adjacent summaries. Expanded content and live progress occupy their own space.
      row.linkedStep = (kind === 'process' || kind === 'changedFiles') && !message.running &&
        !message.expanded && message.items.length > 0 && message.changeCount > 0;
      next.push(row);
    };
    const addMarkdown = (message: ChatMessageState, content: ChatContentBlockState, inset: boolean): void => {
      this.markdown(content, active).forEach((block: MarkdownBlockState) => {
        add(content.id + ':md:' + block.id, 'markdown', message, content, block, inset);
      });
    };
    const addContent = (message: ChatMessageState, content: ChatContentBlockState, inset: boolean): void => {
      if (content.type === 'text' && content.status !== 'failed' && message.role === 'assistant') {
        // Text previews remain readable even when native history provides an on-demand full body.
        addMarkdown(message, content, inset);
        if (content.detailRef) {
          add(content.id + ':content', 'textDetail', message, content, undefined, inset);
          if (content.expanded) add(content.id + ':detail', 'detail', message, content, undefined, inset);
        }
      } else if (content.detailRef) {
        add(content.id + ':content', 'content', message, content, undefined, inset);
        if (content.expanded) add(content.id + ':detail', 'detail', message, content, undefined, inset);
      } else if (content.type === 'text' && content.status !== 'failed') {
        addMarkdown(message, content, inset);
      } else {
        add(content.id + ':content', 'content', message, content, undefined, inset);
        if (content.expanded && content.type === 'thinking') addMarkdown(message, content, inset);
        if (content.expanded && content.type === 'toolCall') {
          if (content.diff) {
            const diff = this.diff(content);
            add(content.id + ':diff-path', 'toolNote', message, content, undefined, inset, (diff.truncated ? (content.diff.patch.trim() ? localized($r('app.string.chat_partial_diff')) : localized($r('app.string.chat_diff_preview_unavailable'))) : '') + content.diff.path);
            diff.chunks.forEach((chunk: ToolDiffChunk) => {
              add(content.id + ':diff:' + chunk.id, 'toolDiff', message, content, undefined, inset, '', chunk);
            });
            const notice = toolDiffNotice(content.diff, content.status, diff.truncated);
            if (notice) add(content.id + ':diff-notice', 'toolNote', message, content, undefined, inset, notice);
            if (content.status === 'failed' && content.output)
              add(content.id + ':output', 'toolText', message, content, undefined, inset, localized($r('app.string.chat_execution_error_n')) + content.output);
          } else {
            if (content.toolName === 'write' || content.toolName === 'edit') {
              const notice = toolDiffNotice(undefined, content.status);
              if (notice) add(content.id + ':diff-notice', 'toolNote', message, content, undefined, inset, notice);
            }
            if (content.input) add(content.id + ':input', 'toolText', message, content, undefined, inset, localized($r('app.string.chat_input_n')) + content.input);
            if (content.output) add(content.id + ':output', 'toolText', message, content, undefined, inset, localized($r('app.string.chat_output_preview_n')) + content.output);
            else if (content.status !== 'running') add(content.id + ':empty', 'toolText', message, content, undefined, inset, localized($r('app.string.chat_no_text_output')));
          }
        }
      }
    };
    // Tool work opens with the agent header, so it reads as part of the reply that follows it.
    let turnHeader = false;
    messages.forEach((message: ChatMessageState) => {
      if (message.kind === 'process') {
        const visible = message.items.length > 0 || message.running;
        if (!turnHeader && (visible || message.changeCount > 0)) { add(message.id + ':header', 'header', message); turnHeader = true; }
        if (visible) add(message.id + ':process', 'process', message);
        if (message.expanded) message.items.forEach((content: ChatContentBlockState) => addContent(message, content, true));
        if (message.changeCount > 0) {
          add(message.id + ':files', 'changedFiles', message);
          if (message.filesExpanded) {
            if (message.filesLoading || message.filesError) add(message.id + ':files-state', 'changedFilesState', message);
            message.changedFiles.forEach((file: ProcessFileChange): void => {
              add(message.id + ':file:' + file.path, 'changedFile', message);
              next[next.length - 1].changedFile = file;
            });
          }
        }
      } else if (message.kind === 'artifact') {
        if (!turnHeader) { add(message.id + ':header', 'header', message); turnHeader = true; }
        message.blocks.forEach((content: ChatContentBlockState) => addContent(message, content, false));
      } else if (message.role !== 'assistant') {
        turnHeader = false;
        add(message.id + ':message', 'message', message);
        message.blocks.filter((content: ChatContentBlockState) => !!content.detailRef && content.type !== 'image')
          .forEach((content: ChatContentBlockState) => addContent(message, content, false));
      } else if (message.blocks.length > 0 || message.error || message.status === 'interrupted') {
        if (!turnHeader) add(message.id + ':header', 'header', message);
        turnHeader = false;
        message.blocks.forEach((content: ChatContentBlockState) => addContent(message, content, false));
        if (message.error) add(message.id + ':error', 'error', message, undefined, undefined, false, message.error);
        else if (message.status === 'interrupted' && message.id !== recoveryMessageId)
          add(message.id + ':interrupted', 'notice', message, undefined, undefined, false, localized($r('app.string.chat_this_turn_was_interrupted')));
        if (assistantReplyText(message).trim()) add(message.id + ':reply-actions', 'replyActions', message);
      }
      // A stop before the first reply, or during tool use, still belongs to this turn's tail.
      if (message.id === recoveryMessageId && !message.error && next[next.length - 1]?.kind !== 'replyActions')
        add(message.id + ':reply-actions', 'replyActions', message);
    });
    // Keep collapsed blocks cached, but release content from deleted messages and previous tasks.
    messages.forEach((message: ChatMessageState) => {
      message.blocks.forEach((block: ChatContentBlockState) => active.add(block.id));
      message.items.forEach((block: ChatContentBlockState) => active.add(block.id));
    });
    this.parsed.forEach((_value: ParsedContent, key: string) => { if (!active.has(key)) this.parsed.delete(key); });
    this.diffs.forEach((_value: ParsedToolDiff, key: string) => { if (!active.has(key)) this.diffs.delete(key); });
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
      // LazyForEach forbids mixing legacy notifications with onDatasetChange for one listener.
      this.listeners.forEach((listener: DataChangeListener) => listener.onDatasetChange([
        { type: DataOperationType.RELOAD }
      ]));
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
