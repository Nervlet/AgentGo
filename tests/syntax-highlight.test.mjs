import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { runInNewContext } from 'node:vm';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const require = createRequire(import.meta.url);
const candidates = [
  process.env.NERVLET_TYPESCRIPT,
  join(root, 'node_modules/typescript/lib/typescript.js'),
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js',
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor-ohos-plugin/node_modules/typescript/lib/typescript.js'
].filter(Boolean);
const compilerPath = candidates.find(existsSync);
if (!compilerPath) {
  throw new Error('TypeScript 未找到。将 NERVLET_TYPESCRIPT 指向已有的 typescript/lib/typescript.js 后重新运行。');
}
const ts = require(compilerPath);

function compile(relativePath) {
  const result = ts.transpileModule(readFileSync(join(root, relativePath), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
    reportDiagnostics: true,
    fileName: relativePath.replace(/\.ets$/, '.ts')
  });
  const errors = result.diagnostics.filter(diagnostic => diagnostic.category === ts.DiagnosticCategory.Error);
  assert.equal(errors.length, 0, `TypeScript syntax errors in ${relativePath}`);
  return result.outputText;
}

const syntaxModule = { exports: {} };
runInNewContext(compile('entry/src/main/ets/model/SyntaxHighlight.ets'), { exports: syntaxModule.exports });
const { highlightCode, codeLanguage } = syntaxModule.exports;
function highlighted(path, source) {
  const result = highlightCode(path, source);
  assert.equal(result.tokens.map(token => token.text).join(''), source, 'Highlighting must preserve every source character');
  assert.equal(result.lineCount, source.split('\n').length);
  return result;
}
const tokenTexts = (result, kind) => Array.from(result.tokens.filter(token => token.kind === kind), token => token.text);

test('TS keywords, parameter types, function calls and literals receive distinct token kinds', () => {
  const code = highlighted('callback.ts', 'export function resolve(next: string | null): string { return next.startsWith("/") ? next : "/dashboard"; }');
  assert.ok(tokenTexts(code, 'keyword').includes('export'));
  assert.ok(tokenTexts(code, 'keyword').includes('return'));
  assert.ok(tokenTexts(code, 'type').includes('string'));
  assert.ok(tokenTexts(code, 'function').includes('resolve'));
  assert.ok(tokenTexts(code, 'function').includes('startsWith'));
  assert.ok(tokenTexts(code, 'string').includes('"/dashboard"'));
});

test('comments and escaped strings protect embedded keywords and URLs', () => {
  const source = '/* const hidden = 1;\nreturn hidden; */\nconst url = "https://example.com/return"; // function fake()\nconst title = "say \\"if\\"";';
  const code = highlighted('index.js', source);
  assert.equal(code.language, 'JavaScript');
  assert.ok(tokenTexts(code, 'comment').some(text => text.includes('return hidden')));
  assert.ok(tokenTexts(code, 'string').includes('"https://example.com/return"'));
  assert.ok(!tokenTexts(code, 'keyword').includes('return'));
});

test('multiline templates stay intact, and unfinished strings/comments remain readable', () => {
  const template = '`hello\n'+String.fromCharCode(36)+'{name}`';
  const code = highlighted('index.ts', 'const message = '+template+';\n/* unfinished');
  assert.ok(tokenTexts(code, 'string').includes(template));
  assert.ok(tokenTexts(code, 'comment').includes('/* unfinished'));
  highlighted('index.ts', 'const s = "unfinished\\');
});

test('regex literals containing slashes do not turn into comments; division stays plain', () => {
  const code = highlighted('index.js', 'const pattern = /[a/]+\\/path/gi;\nconst half = total / count / 2;');
  assert.ok(tokenTexts(code, 'string').includes('/[a/]+\\/path/gi'));
  assert.equal(tokenTexts(code, 'comment').length, 0);
  assert.ok(!tokenTexts(code, 'string').some(text => text.includes('count')));
});

test('quoted object keys and conditional strings are not confused', () => {
  const source = 'const value = ready ? "yes" : "no"; const object = { "key": "value" };';
  const code = highlighted('index.ts', source);
  assert.ok(tokenTexts(code, 'string').includes('"yes"'));
  assert.ok(tokenTexts(code, 'property').includes('"key"'));
  const escaped = '"say '+String.fromCharCode(92)+'"if'+String.fromCharCode(92)+'""';
  const stringCode = highlighted('index.js', 'const title = '+escaped+';');
  assert.ok(tokenTexts(stringCode, 'string').includes(escaped));
  assert.ok(!tokenTexts(stringCode, 'keyword').includes('if'));
});

test('JSON distinguishes keys, strings, numbers and boolean/null values', () => {
  const code = highlighted('package.json', '{\n  "name": "return", "enabled": true, "count": -1.25e+2, "value": null\n}');
  assert.ok(tokenTexts(code, 'property').includes('"name"'));
  assert.ok(tokenTexts(code, 'string').includes('"return"'));
  assert.ok(tokenTexts(code, 'number').includes('1.25e+2'));
  assert.ok(tokenTexts(code, 'keyword').includes('true'));
});

test('Markdown highlights source headings, links, inline code and fenced code without rendering HTML', () => {
  const source = '# 标题\n\n**强调** 和 `const` [文档](https://example.com)\n\n```ts\n/* multiline\nconst hidden = 1; */\nconst value: string = "你好";\n```\n<script>alert(1)</script>\n';
  const code = highlighted('README.md', source);
  assert.ok(tokenTexts(code, 'heading').includes('# 标题\n'));
  assert.ok(tokenTexts(code, 'link').includes('[文档](https://example.com)'));
  assert.ok(tokenTexts(code, 'comment').some(text => text.includes('const hidden')));
  assert.ok(tokenTexts(code, 'type').includes('string'));
  assert.ok(tokenTexts(code, 'plain').some(text => text.includes('<script>')));
});

test('Markdown fences only close on matching marker and sufficient length', () => {
  const code = highlighted('README.md', '````json\n{"a": true}\n```\n````\n# Heading\n');
  assert.ok(tokenTexts(code, 'property').includes('"a"'));
  assert.ok(tokenTexts(code, 'heading').includes('# Heading\n'));
  highlighted('README.md', '~~~js\nconst n = 1;\n');
});

test('blank lines, CRLF, tabs, Unicode and trailing newline preserve source and line numbering', () => {
  for (const source of ['', '\n', '\r\n\r\n', '\tconst 用户 = "🙂汉字";\r\n\r\n', '# 标题\n\n结尾\n']) {
    for (const file of ['x.ts', 'x.js', 'x.json', 'x.md', 'x.txt']) highlighted(file, source);
  }
  assert.equal(highlighted('x.ts', 'one\n\nthree\n').lineCount, 4);
});

test('unknown file extensions and large sources degrade to plain text without truncation', () => {
  const unknown = highlighted('main.py', 'return "text"\n');
  assert.equal(unknown.language, '纯文本');
  assert.equal(unknown.tokens.length, 1);
  const large = highlighted('index.js', 'const x = 1;\n'.repeat(20000));
  assert.equal(large.language, '纯文本');
  assert.equal(large.tokens.length, 1);
  assert.equal(codeLanguage('INDEX.MJS'), 'javascript');
  assert.equal(codeLanguage('Index.ets'), 'typescript');
});

test('both code palettes maintain readable contrast on their actual preview backgrounds', () => {
  function luminance(hex) {
    const values = hex.replace('#','').match(/../g).map(pair => parseInt(pair,16)/255)
      .map(value => value <= 0.04045 ? value/12.92 : ((value+0.055)/1.055)**2.4);
    return values[0]*0.2126 + values[1]*0.7152 + values[2]*0.0722;
  }
  for (const mode of ['base', 'dark']) {
    const colors = JSON.parse(readFileSync(join(root, 'entry/src/main/resources', mode, 'element/color.json'), 'utf8')).color;
    const bg = luminance(colors.find(color => color.name === 'panel_background').value);
    for (const color of colors.filter(color => color.name.startsWith('syntax_'))) {
      const fg = luminance(color.value);
      const contrast = (Math.max(bg,fg)+0.05)/(Math.min(bg,fg)+0.05);
      assert.ok(contrast >= 4.5, mode+' '+color.name+' has insufficient contrast: '+contrast);
    }
  }
});
