import MarkdownIt from 'markdown-it';
export { DOCUMENT_ORIGIN, renderWorkspaceMarkdown } from './document.js';
import hljs from 'highlight.js/lib/core';
import javascript from 'highlight.js/lib/languages/javascript';
import typescript from 'highlight.js/lib/languages/typescript';
import json from 'highlight.js/lib/languages/json';
import bash from 'highlight.js/lib/languages/bash';
import python from 'highlight.js/lib/languages/python';
import yaml from 'highlight.js/lib/languages/yaml';
import go from 'highlight.js/lib/languages/go';
import rust from 'highlight.js/lib/languages/rust';
import cpp from 'highlight.js/lib/languages/cpp';
import css from 'highlight.js/lib/languages/css';
import xml from 'highlight.js/lib/languages/xml';
import sql from 'highlight.js/lib/languages/sql';
import diff from 'highlight.js/lib/languages/diff';

for (const [name, language] of Object.entries({ javascript, typescript, json, bash, python, yaml, go, rust, cpp, css, xml, sql, diff })) {
  hljs.registerLanguage(name, language);
}
hljs.registerAliases(['ets', 'arkts'], { languageName: 'typescript' });
const markdown = new MarkdownIt({ html: false, linkify: true, typographer: false, maxNesting: 24 });
const safeLink = value => /^https?:\/\/[^\s/@?#]+(?::\d+)?(?:[/?#]|$)/i.test(value) && !/[\s\u0000-\u001f\u007f]/.test(value);
markdown.validateLink = safeLink;

const run = (text, style = {}) => ({ text, bold: false, italic: false, strike: false, code: false, href: '', ...style });
function inline(tokens = []) {
  const runs = [];
  let bold = 0, italic = 0, strike = 0, href = '';
  for (const token of tokens) {
    if (token.type === 'strong_open') bold++;
    else if (token.type === 'strong_close') bold--;
    else if (token.type === 'em_open') italic++;
    else if (token.type === 'em_close') italic--;
    else if (token.type === 's_open') strike++;
    else if (token.type === 's_close') strike--;
    else if (token.type === 'link_open') href = safeLink(token.attrGet('href') || '') ? token.attrGet('href') : '';
    else if (token.type === 'link_close') href = '';
    else {
      const text = token.type === 'softbreak' || token.type === 'hardbreak' ? '\n' :
        token.type === 'image' ? '图片：' + (token.content || token.attrGet('alt') || '查看图片') : token.content;
      if (text) runs.push(run(text, { bold: bold > 0, italic: italic > 0, strike: strike > 0,
        code: token.type === 'code_inline', href: token.type === 'image' ?
          (safeLink(token.attrGet('src') || '') ? token.attrGet('src') : '') : href }));
    }
  }
  return runs;
}

function syntaxKind(className) {
  if (/comment|quote/.test(className)) return 'comment';
  if (/string|regexp|addition/.test(className)) return 'string';
  if (/number|literal/.test(className)) return 'number';
  if (/keyword|meta|deletion/.test(className)) return 'keyword';
  if (/title|function/.test(className)) return 'function';
  if (/type|built_in/.test(className)) return 'type';
  if (/attr|variable|symbol|tag|selector/.test(className)) return 'property';
  return 'plain';
}
const decode = text => text.replace(/&(amp|lt|gt|quot|#x27);/g, entity =>
  ({ '&amp;': '&', '&lt;': '<', '&gt;': '>', '&quot;': '"', '&#x27;': "'" })[entity]);
export function highlightCode(source, language) {
  const plain = [{ text: source, kind: 'plain' }];
  if (!language || !hljs.getLanguage(language) || source.length > 32000) return plain;
  try {
    const html = hljs.highlight(source, { language, ignoreIllegals: true }).value;
    const output = [], stack = ['plain'];
    for (const match of html.matchAll(/<span class="([^"]*)">|<\/span>|([^<]+)/g)) {
      if (match[1]) stack.push(syntaxKind(match[1]));
      else if (match[0] === '</span>') stack.pop();
      else output.push({ text: decode(match[2]), kind: stack[stack.length - 1] || 'plain' });
    }
    // Treat the highlighter as presentation only: never lose or transform source text.
    return output.map(token => token.text).join('') === source ? output : plain;
  } catch { return plain; }
}

function block(id, kind, values = {}) {
  return { id, kind, level: 0, indent: 0, quote: 0, marker: '', runs: [], code: '', language: '', highlight: [], rows: [], ...values };
}
const fallback = source => [block('0-plain', 'paragraph', { runs: [run(source)] })];

/** Offline parse -> native presentation data. No HTML, remote images or executable content is rendered. */
export function parseMarkdown(source) {
  if (!source) return [];
  if (source.length > 256000) return fallback(source);
  try {
    const tokens = markdown.parse(source, {}), blocks = [], lists = [], identities = new Map();
    let quote = 0, heading = 0, pendingMarker = '', line = 0;
    const add = (token, kind, values = {}) => {
      const start = token.map?.[0] ?? line;
      const prefix = start + '-' + kind;
      const index = identities.get(prefix) || 0; identities.set(prefix, index + 1);
      blocks.push(block(prefix + '-' + index, kind, { indent: Math.min(6, Math.max(0, lists.length - 1)),
        quote: Math.min(3, quote), marker: pendingMarker, ...values }));
      pendingMarker = '';
    };
    for (let index = 0; index < tokens.length; index++) {
      const token = tokens[index];
      if (token.map) line = token.map[0];
      if (token.type === 'blockquote_open') quote++;
      else if (token.type === 'blockquote_close') quote--;
      else if (token.type === 'heading_open') heading = Number(token.tag.slice(1));
      else if (token.type === 'heading_close') heading = 0;
      else if (token.type === 'bullet_list_open' || token.type === 'ordered_list_open') {
        lists.push({ ordered: token.type === 'ordered_list_open', number: Number(token.attrGet('start') || 1) });
      } else if (token.type === 'bullet_list_close' || token.type === 'ordered_list_close') lists.pop();
      else if (token.type === 'list_item_open') {
        const list = lists[lists.length - 1]; pendingMarker = list?.ordered ? list.number++ + '.' : '•';
      } else if (token.type === 'list_item_close') pendingMarker = '';
      else if (token.type === 'inline') {
        const runs = inline(token.children);
        if (pendingMarker && runs[0]?.text.match(/^\[[ xX]\] /)) {
          pendingMarker = runs[0].text[1] === ' ' ? '☐' : '☑'; runs[0].text = runs[0].text.slice(4);
        }
        add(token, heading ? 'heading' : 'paragraph', { level: heading, runs });
      } else if (token.type === 'fence' || token.type === 'code_block') {
        const language = (token.info || '').trim().split(/\s+/)[0].toLowerCase().slice(0, 40);
        add(token, 'code', { code: token.content, language, highlight: highlightCode(token.content, language) });
      } else if (token.type === 'hr') add(token, 'rule');
      else if (token.type === 'table_open') {
        const rows = []; let row, cell, header = false;
        while (++index < tokens.length && tokens[index].type !== 'table_close') {
          const part = tokens[index];
          if (part.type === 'thead_open') header = true;
          else if (part.type === 'thead_close') header = false;
          else if (part.type === 'tr_open') { row = { header, cells: [] }; rows.push(row); }
          else if (part.type === 'th_open' || part.type === 'td_open') {
            cell = { runs: [], align: (part.attrGet('style') || '').replace('text-align:', '') }; row.cells.push(cell);
          } else if (part.type === 'inline') cell.runs = inline(part.children);
        }
        add(token, 'table', { rows });
      }
    }
    return blocks.length <= 2000 ? blocks : fallback(source);
  } catch { return fallback(source); }
}
