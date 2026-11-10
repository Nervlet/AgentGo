import { localized, localizationLocale } from '../../../shared/i18n/Localization';
import { ChatMessage } from '../../../core/workspace/WorkbenchModels';
import { AgentNavigationEntry } from '../../../core/agent/AgentProtocol';
import { localClockTime } from '../../../shared/model/ClockTime';

export interface ConversationAnchor {
  id: string;
  messageId: string;
  messageIndex: number;
  piEntryId?: string;
  role: string;
  label: string;
  preview: string;
  time: string;
}

const MAX_SOURCE_LENGTH: number = 8192;
const LABEL_LENGTH: number = 32;
const PREVIEW_LENGTH: number = 140;

/** A plain-text excerpt only; navigation never interprets Markdown or HTML. */
function excerptText(text: string): string {
  let source = text.slice(0, MAX_SOURCE_LENGTH);
  const last = source.charCodeAt(source.length - 1);
  if (last >= 0xd800 && last <= 0xdbff) source = source.slice(0, -1);
  return source
    .replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1\s*>/gi, '')
    .replace(/<!--[\s\S]*?-->/g, '')
    .replace(/<[^>\r\n]*>/g, '')
    .replace(/^\s*(`{3,}|~{3,})[^\n]*$/gm, '')
    .replace(/!\[([^\]]*)\]\([^\n)]*\)/g, '$1')
    .replace(/\[([^\]]+)\]\([^\n)]*\)/g, '$1')
    .replace(/\[([^\]]+)\]\[[^\]]*\]/g, '$1')
    .replace(/^\s{0,3}(#{1,6}\s+|>\s*|[-+*]\s+|\d+[.)]\s+)/gm, '')
    .replace(/^[ \t]*[-*_]{3,}[ \t]*$/gm, '')
    .replace(/\*\*([^*]+)\*\*/g, '$1')
    .replace(/__([^_]+)__/g, '$1')
    .replace(/(^|[\s(])\*([^*\n]+)\*(?=$|[\s.,!?。，！？)])/g, '$1$2')
    .replace(/(^|[\s(])_([^_\n]+)_(?=$|[\s.,!?。，！？)])/g, '$1$2')
    .replace(/~~([^~]+)~~/g, '$1')
    .replace(/`+/g, '')
    .replace(/&(?:nbsp|#160);/gi, ' ')
    .replace(/&amp;/gi, '&')
    .replace(/&quot;/gi, '"')
    .replace(/&#(?:39|x27);/gi, "'")
    .replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g, '')
    .replace(/[ \t]+/g, ' ')
    .replace(/\n[ \t]*\n+/g, '\n')
    .trim();
}

function shorten(text: string, length: number): string {
  const characters: string[] = Array.from(text.replace(/\s+/g, ' ').trim());
  return characters.length <= length ? characters.join('') : characters.slice(0, length - 1).join('') + '…';
}

function anchorLabel(message: ChatMessage, text: string): string {
  const first = text.split(/\n|[。！？!?]|\.(?=\s|$)/)[0].trim();
  return shorten(first || text, LABEL_LENGTH) ||
    (message.role === 'user' ? localized($r('app.string.chat_new_message')) : (message.role === 'assistant' ? localized($r('app.string.chat_assistant_reply')) : localized($r('app.string.chat_chat_start'))));
}

export interface ConversationExcerpt {
  label: string;
  preview: string;
  hasText: boolean;
}

interface CachedConversationExcerpt {
  language: string;
  source: string;
  role: string;
  excerpt: ConversationExcerpt;
}

/** Per-pane cache; old text is referenced, never copied or persisted. */
export class ConversationNavigationCache {
  private entries: Map<string, CachedConversationExcerpt> = new Map<string, CachedConversationExcerpt>();

  get size(): number { return this.entries.size; }

  clear(): void { this.entries.clear(); }

  retain(messages: ChatMessage[]): void {
    const ids = new Set<string>(messages.map((message: ChatMessage) => message.id));
    this.entries.forEach((_entry: CachedConversationExcerpt, id: string) => {
      if (!ids.has(id)) this.entries.delete(id);
    });
  }

  get(message: ChatMessage): ConversationExcerpt {
    const cached = this.entries.get(message.id);
    if (cached && cached.source === message.text && cached.role === message.role && cached.language === localizationLocale()) return cached.excerpt;
    const text = excerptText(message.text);
    const excerpt: ConversationExcerpt = { label: anchorLabel(message, text),
      preview: shorten(text, PREVIEW_LENGTH), hasText: text.length > 0 };
    this.entries.set(message.id, { source: message.text, role: message.role, language: localizationLocale(), excerpt });
    return excerpt;
  }
}

/** Anchors depend on message identity, never on a streaming assistant's text. */
export function conversationAnchors(messages: ChatMessage[], cache?: ConversationNavigationCache): ConversationAnchor[] {
  const excerpts = cache ?? new ConversationNavigationCache();
  excerpts.retain(messages);
  if (messages.length === 0) return [];
  const indices: number[] = [];
  const firstUser = messages.findIndex((message: ChatMessage) => message.role === 'user');
  if (firstUser >= 0) {
    // Keep introductory assistant/system content reachable above the first user turn.
    const leading = messages.findIndex((message: ChatMessage, index: number) =>
      index < firstUser && excerpts.get(message).hasText);
    if (leading >= 0) indices.push(leading);
    messages.forEach((message: ChatMessage, index: number) => {
      if (message.role === 'user') indices.push(index);
    });
  } else {
    messages.forEach((message: ChatMessage, index: number) => {
      if (message.role === 'assistant' && excerpts.get(message).hasText) indices.push(index);
    });
    // A system-only or still-empty restored conversation remains navigable.
    if (indices.length === 0) {
      const firstContent = messages.findIndex((message: ChatMessage) => excerpts.get(message).hasText);
      indices.push(firstContent >= 0 ? firstContent : 0);
    } else {
      const firstContent = messages.findIndex((message: ChatMessage) => excerpts.get(message).hasText);
      if (firstContent >= 0 && firstContent < indices[0]) indices.unshift(firstContent);
    }
  }
  return indices.map((messageIndex: number, index: number): ConversationAnchor => {
    const message = messages[messageIndex];
    const own = excerpts.get(message);
    let preview = own.preview;
    const end = index + 1 < indices.length ? indices[index + 1] : messages.length;
    for (let next = messageIndex + 1; next < end; next++) {
      if (messages[next].role !== 'assistant') continue;
      const reply = excerpts.get(messages[next]);
      if (reply.hasText) { preview = reply.preview; break; }
    }
    return { id: 'anchor-' + message.id, messageId: message.id, messageIndex, piEntryId: message.piEntryId, role: message.role,
      label: own.label, preview, time: message.time };
  });
}

/** Full-history excerpts and mounted rows share native entry IDs, including after a checkpoint. */
export function indexedConversationAnchors(entries: AgentNavigationEntry[], loaded: ConversationAnchor[], cached?: ConversationAnchor[]): ConversationAnchor[] {
  const byEntry = new Map<string, ConversationAnchor>();
  loaded.forEach((anchor: ConversationAnchor): void => { if (anchor.piEntryId) byEntry.set(anchor.piEntryId, anchor); });
  const directory = cached ?? entries.map((entry: AgentNavigationEntry): ConversationAnchor => {
    const text = excerptText(entry.text);
    const first = text.split(/\n|[。！？!?]|\.(?=\s|$)/)[0].trim();
    const messageId = 'agent-pi-' + entry.piEntryId;
    return { id: 'anchor-' + messageId, messageId, piEntryId: entry.piEntryId, messageIndex: entry.messageIndex, role: entry.role,
      label: shorten(first || text, LABEL_LENGTH) || (entry.role === 'user' ? localized($r('app.string.chat_new_message')) : localized($r('app.string.chat_assistant_reply'))),
      preview: shorten(excerptText(entry.preview), PREVIEW_LENGTH), time: localClockTime(entry.createdAt) };
  });
  const anchors = directory.map((anchor: ConversationAnchor): ConversationAnchor => {
    const mounted = anchor.piEntryId ? byEntry.get(anchor.piEntryId) : undefined;
    return mounted && mounted.messageId !== anchor.messageId ? { id: mounted.id, messageId: mounted.messageId,
      messageIndex: anchor.messageIndex, piEntryId: anchor.piEntryId, role: anchor.role,
      label: anchor.label, preview: anchor.preview, time: anchor.time } : anchor;
  });
  const ids = new Set<string>(entries.map((entry: AgentNavigationEntry) => entry.piEntryId));
  // A new live question can precede the next native checkpoint. Keep it reachable without inventing a leading turn.
  loaded.forEach((anchor: ConversationAnchor): void => {
    if ((anchor.role === 'user' || entries.length === 0) && (!anchor.piEntryId || !ids.has(anchor.piEntryId))) anchors.push(anchor);
  });
  return anchors;
}

function normalizedCount(count: number): number {
  return Number.isFinite(count) ? Math.max(0, Math.min(Number.MAX_SAFE_INTEGER, Math.floor(count))) : 0;
}

/** Touch coordinates include both ends of the rail; empty data has no target. */
export function navigationIndexAt(y: number, height: number, count: number): number {
  const size = normalizedCount(count);
  if (size === 0) return -1;
  if (!Number.isFinite(height) || height <= 0 || size === 1) return 0;
  if (y === Number.POSITIVE_INFINITY) return size - 1;
  const position = Number.isFinite(y) ? Math.max(0, Math.min(height, y)) : 0;
  return Math.round((position / height) * (size - 1));
}

/**
 * Visual slots in O(maxTicks), not O(count). They are not message indices.
 * Selection is rendered separately so scrubbing never displaces a tick.
 */
export function navigationTicks(count: number, maxTicks: number): number[] {
  const size = normalizedCount(count);
  if (size === 0) return [];
  const budget = Math.min(size, Math.max(3, Number.isFinite(maxTicks) ? Math.floor(maxTicks) : 3));
  if (budget === 1) return [0];
  const ticks: number[] = [];
  for (let step = 0; step < budget; step++) ticks.push(step);
  return ticks;
}

export interface NavigationTickRange { start: number; end: number; }

/** Inclusive viewport bounds; a dense rail groups turns without inventing visible turns. */
export function navigationTickRange(count: number, tickCount: number, first: number, last: number): NavigationTickRange {
  const size = normalizedCount(count);
  const slots = normalizedCount(tickCount);
  if (size === 0 || slots === 0 || !Number.isFinite(first) || !Number.isFinite(last)) return { start: -1, end: -1 };
  const start = Math.max(0, Math.floor(first));
  const end = Math.min(size - 1, Math.floor(last));
  if (end < start) return { start: -1, end: -1 };
  return { start: Math.round(start / Math.max(1, size - 1) * (slots - 1)),
    end: Math.round(end / Math.max(1, size - 1) * (slots - 1)) };
}
