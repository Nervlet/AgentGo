export type SyntaxKind = 'plain' | 'keyword' | 'string' | 'number' | 'comment' | 'function' | 'type' | 'property' | 'heading' | 'markup' | 'link';
export type CodeLanguage = 'typescript' | 'javascript' | 'json' | 'markdown' | 'text';
export interface SyntaxToken { text: string; kind: SyntaxKind; }
export interface HighlightedCode { tokens: SyntaxToken[]; language: string; lineCount: number; }
const KEYWORDS = new Set<string>(('abstract as async await break case catch class const continue debugger declare default delete do else enum export extends finally for from function get if implements import in infer instanceof interface is keyof let namespace new of private protected public readonly return satisfies set static super switch this throw try type typeof var void while with yield').split(' '));
const TYPES = new Set<string>(('any bigint boolean never number object string symbol unknown Array Promise Record Partial Pick Omit Map Set Date Error').split(' '));
const LITERALS = new Set<string>(['true', 'false', 'null', 'undefined', 'NaN', 'Infinity']);

export function codeLanguage(path: string): CodeLanguage {
  const ext = path.split('.').pop()?.toLowerCase() ?? '';
  if (['ts', 'tsx', 'mts', 'cts', 'ets'].includes(ext)) return 'typescript';
  if (['js', 'jsx', 'mjs', 'cjs'].includes(ext)) return 'javascript';
  if (['json', 'jsonc'].includes(ext)) return 'json';
  if (['md', 'markdown'].includes(ext)) return 'markdown';
  return 'text';
}
function languageLabel(language: CodeLanguage): string {
  if (language === 'typescript') return 'TypeScript';
  if (language === 'javascript') return 'JavaScript';
  if (language === 'json') return 'JSON';
  if (language === 'markdown') return 'Markdown';
  return '纯文本';
}
function append(tokens: SyntaxToken[], text: string, kind: SyntaxKind): void {
  if (text.length === 0) return;
  const previous = tokens[tokens.length - 1];
  if (previous && previous.kind === kind) previous.text += text;
  else tokens.push({ text, kind });
}
function quotedEnd(source: string, start: number, quote: string): number {
  let cursor = start + 1;
  while (cursor < source.length) {
    if (source[cursor] === '\\') { cursor += 2; continue; }
    if (source[cursor] === quote) return cursor + 1;
    if (quote !== '`' && (source[cursor] === '\n' || source[cursor] === '\r')) return cursor;
    cursor += 1;
  }
  return source.length;
}
function regexEnd(source: string, start: number): number {
  let inClass = false;
  let cursor = start + 1;
  while (cursor < source.length) {
    const char = source[cursor];
    if (char === '\n' || char === '\r') return start;
    if (char === '\\') { cursor += 2; continue; }
    if (char === '[') inClass = true;
    else if (char === ']') inClass = false;
    else if (char === '/' && !inClass) {
      cursor += 1;
      while (cursor < source.length && /[dgimsuvy]/.test(source[cursor])) cursor += 1;
      return cursor;
    }
    cursor += 1;
  }
  return start;
}
function scriptTokens(source: string, language: CodeLanguage): SyntaxToken[] {
  const tokens: SyntaxToken[] = [];
  const json = language === 'json';
  let cursor = 0;
  let canStartRegex = true;
  let previousSymbol = '';
  while (cursor < source.length) {
    const char = source[cursor];
    const next = source[cursor + 1];
    if (/\s/.test(char)) {
      let end = cursor + 1;
      while (end < source.length && /\s/.test(source[end])) end += 1;
      append(tokens, source.slice(cursor, end), 'plain'); cursor = end; continue;
    }
    if (char === '/' && (next === '/' || next === '*')) {
      const marker = next === '/' ? source.indexOf('\n', cursor + 2) : source.indexOf('*/', cursor + 2);
      const end = marker < 0 ? source.length : marker + (next === '/' ? 0 : 2);
      append(tokens, source.slice(cursor, end), 'comment'); cursor = end; continue;
    }
    if (char === '"' || (!json && (char === "'" || char === '`'))) {
      const end = Math.min(quotedEnd(source, cursor, char), source.length);
      const keyPosition = json || previousSymbol === '{' || previousSymbol === ',';
      append(tokens, source.slice(cursor, end), keyPosition && /^\s*:/.test(source.slice(end)) ? 'property' : 'string');
      cursor = end; canStartRegex = false; previousSymbol = ''; continue;
    }
    if (!json && char === '/' && canStartRegex) {
      const end = regexEnd(source, cursor);
      if (end > cursor) { append(tokens, source.slice(cursor, end), 'string'); cursor = end; canStartRegex = false; previousSymbol = ''; continue; }
    }
    const number = /^(?:0[xX][\da-fA-F][\da-fA-F_]*|0[bB][01][01_]*|0[oO][0-7][0-7_]*|(?:\d[\d_]*(?:\.[\d_]*)?|\.\d[\d_]*)(?:[eE][+-]?\d[\d_]*)?)n?/.exec(source.slice(cursor));
    if (number) { append(tokens, number[0], 'number'); cursor += number[0].length; canStartRegex = false; previousSymbol = ''; continue; }
    const identifier = /^[a-zA-Z_$][\w$]*/.exec(source.slice(cursor));
    if (identifier) {
      const word = identifier[0];
      const tail = source.slice(cursor + word.length);
      let kind: SyntaxKind = 'plain';
      if (LITERALS.has(word)) kind = 'keyword';
      else if (!json && KEYWORDS.has(word)) kind = 'keyword';
      else if (!json && TYPES.has(word)) kind = 'type';
      else if (!json && /^\s*\(/.test(tail)) kind = 'function';
      else if (!json && /^\s*:/.test(tail)) kind = 'property';
      append(tokens, word, kind); cursor += word.length; previousSymbol = '';
      canStartRegex = ['return', 'throw', 'case', 'yield', 'await', 'typeof', 'void', 'delete', 'in', 'of'].includes(word);
      continue;
    }
    append(tokens, char, 'plain'); previousSymbol = char;
    canStartRegex = /[=(:,;!&|?{}\[+*%~<>-]/.test(char);
    cursor += 1;
  }
  return tokens;
}
function fencedLanguage(name: string): CodeLanguage {
  const lower = name.toLowerCase();
  if (['ts', 'typescript', 'tsx', 'ets'].includes(lower)) return 'typescript';
  if (['js', 'javascript', 'jsx'].includes(lower)) return 'javascript';
  if (['json', 'jsonc'].includes(lower)) return 'json';
  return 'text';
}
function markdownInline(source: string): SyntaxToken[] {
  const tokens: SyntaxToken[] = [];
  const pattern = /(`+)([^`\r\n]*?)\1|!?\[[^\]\r\n]*\]\([^\r\n)]*\)|\*\*[^*\r\n]+\*\*|__[^_\r\n]+__|\*[^*\r\n]+\*|_[^_\r\n]+_/g;
  let cursor = 0;
  let match: RegExpExecArray | null = pattern.exec(source);
  while (match) {
    append(tokens, source.slice(cursor, match.index), 'plain');
    const text = match[0];
    append(tokens, text, text.startsWith('`') ? 'string' : text.includes('](') ? 'link' : 'markup');
    cursor = match.index + text.length;
    match = pattern.exec(source);
  }
  append(tokens, source.slice(cursor), 'plain');
  return tokens;
}
function markdownTokens(source: string): SyntaxToken[] {
  const tokens: SyntaxToken[] = [];
  const lines = source.match(/[^\n]*\n|[^\n]+$/g) ?? [];
  let fence = '';
  let language: CodeLanguage = 'text';
  let code = '';
  for (const line of lines) {
    const match = /^ {0,3}(`{3,}|~{3,})([^\r\n]*)/.exec(line);
    if (fence !== '') {
      if (match && match[1][0] === fence[0] && match[1].length >= fence.length && match[2].trim() === '') {
        const inner = language === 'text' ? [{ text: code, kind: 'plain' } as SyntaxToken] : scriptTokens(code, language);
        for (const token of inner) append(tokens, token.text, token.kind);
        append(tokens, line, 'markup'); fence = ''; code = '';
      } else code += line;
    } else if (match) {
      fence = match[1]; language = fencedLanguage(match[2].trim().split(/\s+/)[0]);
      append(tokens, line, 'markup');
    } else if (/^ {0,3}#{1,6}(?:\s|$)/.test(line)) append(tokens, line, 'heading');
    else {
      const prefix = /^\s*(?:>\s?|[-+*]\s+|\d+[.)]\s+)/.exec(line);
      if (prefix) append(tokens, prefix[0], 'markup');
      const inner = markdownInline(prefix ? line.slice(prefix[0].length) : line);
      for (const token of inner) append(tokens, token.text, token.kind);
    }
  }
  if (fence !== '') {
    const inner = language === 'text' ? [{ text: code, kind: 'plain' } as SyntaxToken] : scriptTokens(code, language);
    for (const token of inner) append(tokens, token.text, token.kind);
  }
  return tokens;
}

// Pure, offline tokenization: token text is always a slice of the original source.
export function highlightCode(path: string, source: string): HighlightedCode {
  const language = codeLanguage(path);
  const lineCount = source.split('\n').length;
  // Bound token creation for large files, retaining all text for reading and copying.
  if (language === 'text' || source.length > 200000) return { tokens: [{ text: source, kind: 'plain' }], language: '纯文本', lineCount };
  const tokens = language === 'markdown' ? markdownTokens(source) : scriptTokens(source, language);
  return { tokens, language: languageLabel(language), lineCount };
}
