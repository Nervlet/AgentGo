import { test } from 'node:test';
import assert from 'node:assert/strict';
import { renderWorkspaceMarkdown } from '../src/document.js';
import { parseMarkdown } from '../src/index.js';

const render = (source, path = 'guide/README.md') => renderWorkspaceMarkdown(source, path, 'fixture');
const body = document => document.html.split('<main>')[1].split('</main>')[0];

test('a GitHub-style README renders headings, a relative logo, tables, and native details', () => {
  const readme = '<h1 align="center"><img src="AppScope/resources/base/media/nervlet_icon.png" width="64" alt="" /> AgentGo</h1>\n\n' +
    '[更新日志](CHANGELOG.md) [运行时](packages/remote/README.md#runtime-and-installation)\n\n## 安装\n\n' +
    '<details>\n<summary>键盘快捷键与缩放</summary>\n\n|键|动作|\n|-|-|\n|Enter|提交|\n\n</details>';
  const result = renderWorkspaceMarkdown(readme, 'README.md', 'readme');
  assert.match(body(result), /<h1 align="center">/);
  assert.match(body(result), /<img [^>]*width="64"/);
  assert.deepEqual(result.images, ['AppScope/resources/base/media/nervlet_icon.png']);
  assert.ok(result.links.some(link => link.path === 'CHANGELOG.md'));
  assert.ok(result.links.some(link => link.path === 'packages/remote/README.md' && link.anchor === 'runtime-and-installation'));
  assert.match(body(result), /<h2 id="安装">安装<\/h2>/);
  assert.match(body(result), /<details>\s*<summary>键盘快捷键与缩放<\/summary>\s*<table>/);
  assert.match(result.html, /default-src 'none'; img-src https:\/\/workspace-document\.agentgo\.invalid\/document\/readme\/image\//);
  assert.ok(parseMarkdown(readme).flatMap(block => block.runs).some(run => run.text.includes('<details>') && !run.href));
});

test('anchors follow GitHub heading slugs, and cross-file links are resolved inside the workspace', () => {
  const result = render('# 新的 *标题*\n\n## 新的 标题\n\n[跳转](#新的-标题-1)\n[根](../CHANGELOG.md#版本)\n' +
    '[文件](./说明%20文档.md) [同一页](README.md#新的-标题) <a href="https://example.org/demo">外部</a>');
  assert.match(body(result), /<h2 id="新的-标题-1">/);
  assert.match(body(result), /href="#%E6%96%B0%E7%9A%84-%E6%A0%87%E9%A2%98-1"/);
  assert.deepEqual(result.links, [{ url:'', path:'CHANGELOG.md', anchor:'版本' }, { url:'', path:'guide/说明 文档.md', anchor:'' },
    { url:'https://example.org/demo', path:'', anchor:'' }]);
  assert.doesNotMatch(body(result), /example\.org/);
});

test('only approved markup and rewritten assets survive hostile or malformed HTML', () => {
  const result = render([
    '<script>alert(1)</script><base href="https://example.org"><meta http-equiv="refresh" content="0;url=https://example.org">',
    '<style>body{background:url(https://example.org)}</style><iframe src="https://example.org"></iframe>',
    '<svg><script>alert(2)</script><a href="javascript:alert(3)">click</a></svg>',
    '<form action="https://example.org"><input name="name"/><button>发送</button></form>',
    '<img src="https://example.org/pixel.png" srcset="https://example.org/pixel.png 2x" alt="&lt;script&gt;">',
    '<img src="data:image/png;base64,AAAA" alt="data"><img src="pic.svg" alt="svg">',
    '<img src="../pic.png" style="background:red" onerror="alert(4)" width="100" height="200"/>',
    '<a href="jav&#x61;script:alert(5)" target="_blank" onclick="alert(6)">run</a>',
    '<a href="file:///etc/passwd">file</a><a href="//example.org/s">network</a>',
    '[out](../../secret.md) [encoded](%2e%2e/%2e%2e/secret.md) [encoded abs](%2Fetc%2Fpasswd)',
    '[backslash](%5C..%5Csecret) [controls](./%00.png) [query](./foo?redirect=/etc/passwd)'
  ].join('\n\n'));
  assert.doesNotMatch(body(result), /<\/?(?:script|iframe|svg|meta|base|form|input|style)\b|onerror=|onclick=|srcset=|target=|style=|example\.org/);
  assert.match(body(result), /&lt;script&gt;/);
  assert.deepEqual(result.images, ['pic.png']);
  assert.deepEqual(result.links, []);
  assert.match(body(result), /src="https:\/\/workspace-document\.agentgo\.invalid\/document\/fixture\/image\/0"/);
});

test('repeated images share a bounded asset and ordered list/table presentation survives', () => {
  const result = render('3. Third\n\n|a|b|\n|-|:-:|\n|x|y|\n\n' +
    '![first](pic.png) ![again](./pic.png) ' + Array.from({ length: 20 }, (_, index) => `![${index}](${index}.jpg)`).join(' '));
  assert.equal(result.images.length, 12);
  assert.equal(result.images.filter(path => path === 'guide/pic.png').length, 1);
  assert.match(body(result), /<ol start="3">/);
  assert.match(body(result), /<th align="center">b<\/th>/);
});
