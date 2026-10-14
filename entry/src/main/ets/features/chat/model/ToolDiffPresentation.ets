import { localized, localizationLocale } from '../../../shared/i18n/Localization';
import { AgentToolDiff } from '../../../core/agent/AgentProtocol';

export interface ToolDiffLine {
  id: string; kind: string; oldLine: string; newLine: string; text: string;
}

@Observed
export class ToolDiffChunk {
  id: string;
  header: string;
  lines: ToolDiffLine[];
  columns: number;
  constructor(id: string, header: string, lines: ToolDiffLine[]) {
    this.id = id; this.header = header; this.lines = lines;
    this.columns = lines.reduce((width: number, line: ToolDiffLine): number => Math.max(width, diffTextColumns(line.text)), 0);
  }
}

export interface ToolDiffPresentation {
  chunks: ToolDiffChunk[]; truncated: boolean; parsed: boolean;
}

/** Bound mounted rows and pathological lines, independently of the remote payload limit. */
export const TOOL_DIFF_CHUNK_LINES: number = 12;
const MAX_LINES: number = 1200;
const MAX_LINE_LENGTH: number = 4096;
const MAX_PATCH_LENGTH: number = 192 * 1024;

export function diffTextColumns(text: string): number {
  let width = 0;
  for (let index = 0; index < text.length; index++) {
    const code = text.charCodeAt(index);
    if (code === 9) width += 4 - width % 4;
    else if (code >= 0xDC00 && code <= 0xDFFF) continue;
    else width += code >= 0x1100 ? 2 : 1;
  }
  return width;
}

/** Unified hunks from this tool result only; file headers are never mistaken for changed lines. */
export function presentToolDiff(diff: AgentToolDiff, idPrefix: string = ''): ToolDiffPresentation {
  const result: ToolDiffPresentation = { chunks: [], truncated: diff.truncated || diff.patch.length > MAX_PATCH_LENGTH, parsed: false };
  const source = diff.patch.slice(0, MAX_PATCH_LENGTH).split('\n');
  if (source[source.length - 1] === '') source.pop();
  let oldLine = 0; let newLine = 0; let header = ''; let lines: ToolDiffLine[] = [];
  let chunkIndex = 0; let consumed = 0; let inHunk = false;
  const flush = (): void => {
    if (lines.length === 0) return;
    result.chunks.push(new ToolDiffChunk(idPrefix + 'chunk-' + chunkIndex++, header || localized($r('app.string.chat_diff')), lines));
    lines = [];
  };
  for (let index = 0; index < source.length; index++) {
    const raw = source[index].endsWith('\r') ? source[index].slice(0, -1) : source[index];
    const match = /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@(?:.*)$/.exec(raw);
    if (match && Number.isSafeInteger(Number(match[1])) && Number.isSafeInteger(Number(match[2]))) {
      flush(); oldLine = Number(match[1]); newLine = Number(match[2]);
      header = raw.slice(0, 160); inHunk = true; result.parsed = true;
      continue;
    }
    if (!inHunk && (/^(diff --git |index |--- |\+\+\+ |new file mode |deleted file mode )/.test(raw))) continue;
    if (consumed >= MAX_LINES) { result.truncated = true; break; }
    const prefix = raw.slice(0, 1);
    let kind = 'meta'; let oldNumber = ''; let newNumber = ''; let text = raw;
    if (inHunk && prefix === '+') { kind = 'add'; newNumber = String(newLine++); text = raw.slice(1); }
    else if (inHunk && prefix === '-') { kind = 'remove'; oldNumber = String(oldLine++); text = raw.slice(1); }
    else if (inHunk && prefix === ' ') {
      kind = 'context'; oldNumber = String(oldLine++); newNumber = String(newLine++); text = raw.slice(1);
    }
    if (text.length > MAX_LINE_LENGTH) { text = text.slice(0, MAX_LINE_LENGTH) + ' …'; result.truncated = true; }
    lines.push({ id: 'line-' + index, kind, oldLine: oldNumber, newLine: newNumber, text });
    consumed++;
    if (lines.length >= TOOL_DIFF_CHUNK_LINES) flush();
  }
  flush();
  return result;
}

export function toolDiffNotice(diff: AgentToolDiff | undefined, status: string, localTruncated: boolean = false): string {
  if (!diff) {
    if (status === 'running') return '';
    if (status === 'failed') return localized($r('app.string.chat_this_tool_failed_no_confirmed_file_diff_is_available'));
    if (status === 'interrupted') return localized($r('app.string.chat_this_tool_was_interrupted_no_confirmed_file_diff_was_recorded'));
    return localized($r('app.string.chat_no_file_diff_was_recorded_for_this_tool_call'));
  }
  if (!diff.patch.trim() && diff.truncated) return localized($r('app.string.chat_a_text_preview_is_unavailable_the_file_may_be_binary_or_too_large'));
  if (localTruncated || diff.truncated) return localized($r('app.string.chat_the_diff_preview_is_truncated_and_shows_only_part_of_this_change'));
  if (!diff.patch.trim()) return diff.added === 0 && diff.removed === 0 ? localized($r('app.string.chat_this_operation_produced_no_text_changes')) : localized($r('app.string.chat_no_text_diff_is_available_for_this_change'));
  return '';
}

export function toolDiffFileName(path: string): string {
  return path.split('/').filter((part: string) => !!part).pop() || path;
}

export function toolDiffCount(count: number): string {
  const chinese = localizationLocale().startsWith('zh');
  if (count < (chinese ? 10000 : 1000)) return String(count);
  const large = count >= (chinese ? 100000000 : 1000000);
  const divisor = chinese ? (large ? 100000000 : 10000) : (large ? 1000000 : 1000);
  const value = (count / divisor).toFixed(1).replace(/\.0$/, '');
  return localized(large ? $r('app.string.chat_compact_count_large') :
    $r('app.string.chat_compact_count_small'), value);
}
