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
    result.chunks.push(new ToolDiffChunk(idPrefix + 'chunk-' + chunkIndex++, header || '差异内容', lines));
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
    if (status === 'failed') return '本次工具执行失败，没有可确认的文件差异。';
    if (status === 'interrupted') return '本次工具已中断，未记录可确认的文件差异。';
    return '此工具调用未记录文件差异。';
  }
  if (!diff.patch.trim() && diff.truncated) return '本次修改无法生成文本预览，可能是二进制文件或内容较大。';
  if (localTruncated || diff.truncated) return '差异预览已截断，仅展示本次修改的部分内容。';
  if (!diff.patch.trim()) return diff.added === 0 && diff.removed === 0 ? '本次操作未产生文本差异。' : '本次修改没有可展示的文本差异。';
  return '';
}

export function toolDiffFileName(path: string): string {
  return path.split('/').filter((part: string) => !!part).pop() || path;
}

export function toolDiffCount(count: number): string {
  if (count < 10000) return String(count);
  const divisor = count < 100000000 ? 10000 : 100000000;
  return (count / divisor).toFixed(1).replace(/\.0$/, '') + (divisor === 10000 ? '万' : '亿');
}
