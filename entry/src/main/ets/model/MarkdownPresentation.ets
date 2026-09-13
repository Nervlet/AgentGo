import { MarkdownBlock, MarkdownRun, MarkdownHighlight, MarkdownRow } from '../vendor/chat-markdown/index';
import { ChatMessage } from './WorkbenchModels';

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
export class ChatMessageState {
  id: string;
  role: string;
  text: string;
  time: string;
  constructor(message: ChatMessage) {
    this.id = message.id; this.role = message.role; this.text = message.text; this.time = message.time;
  }
}

export function updateChatMessages(previous: ChatMessageState[], messages: ChatMessage[]): ChatMessageState[] {
  const existing = new Map<string, ChatMessageState>();
  previous.forEach((message: ChatMessageState) => existing.set(message.id, message));
  return messages.map((message: ChatMessage): ChatMessageState => {
    const retained = existing.get(message.id);
    if (retained) {
      if (retained.text !== message.text) retained.text = message.text;
      if (retained.role !== message.role) retained.role = message.role;
      if (retained.time !== message.time) retained.time = message.time;
      return retained;
    }
    return new ChatMessageState(message);
  });
}
