import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { parseMarkdown } from '../src/index.js';
import { loadEts } from '../../../tests/helpers/ets-loader.mjs';
const { updateMarkdownBlocks, updateChatMessages } = loadEts('entry/src/main/ets/features/chat/model/MarkdownPresentation.ets',
  { './ConversationPresentation': loadEts('entry/src/main/ets/features/chat/model/ConversationPresentation.ets'),
    '../../../shared/model/ClockTime': loadEts('entry/src/main/ets/shared/model/ClockTime.ets') }, { Observed: type => type });
const plain = blocks => blocks.flatMap(block => block.runs.map(run => run.text)).join('\n');

test('headings, nested emphasis, inline code, links, references, quotes and breaks become native runs', () => {
  const blocks = parseMarkdown('# 标题\n\n**粗体 *斜体***，`a_b` 和 ~~删除~~ [链接][ref]。\n下一行  \n换行\n\n> 引用\n\n---\n\n[ref]: https://example.com/docs');
  assert.equal(blocks[0].kind, 'heading'); assert.equal(blocks[0].level, 1);
  const runs = blocks[1].runs;
  assert.ok(runs.some(r => r.bold && r.italic && r.text === '斜体'));
  assert.ok(runs.some(r => r.code && r.text === 'a_b'));
  assert.ok(runs.some(r => r.strike && r.text === '删除'));
  assert.ok(runs.some(r => r.href === 'https://example.com/docs'));
  assert.equal(blocks[2].quote, 1); assert.equal(blocks[3].kind, 'rule');
  assert.ok(plain(blocks).includes('下一行'));
});
test('ordered, nested and task lists retain markers and content', () => {
  const blocks = parseMarkdown('3. 第三项\n4. 第四项\n   - 子项\n\n- [x] 已完成\n- [ ] 待办');
  assert.deepEqual(blocks.map(b => b.marker), ['3.', '4.', '•', '☑', '☐']);
  assert.equal(blocks[2].indent, 1); assert.equal(blocks[3].runs[0].text, '已完成');
});
test('tables preserve column alignment, escaped pipes, inline code and header roles', () => {
  const table = parseMarkdown('| 名称 | 值 |\n| :--- | ---: |\n| **状态** | `a\\|b` |')[0];
  assert.equal(table.kind, 'table'); assert.equal(table.rows[0].header, true);
  assert.equal(table.rows[1].header, false); assert.equal(table.rows[1].cells[1].align, 'right');
  assert.equal(table.rows[1].cells[1].runs[0].text, 'a|b');
});
test('fenced and indented code preserve copy text exactly, including Unicode and HTML-looking text', () => {
  for (const language of ['ts', 'ets', 'js', 'json', 'python', 'bash', 'yaml', 'go', 'rust', 'cpp', 'css', 'xml', 'sql', 'diff', 'unknown']) {
    const code = 'const 字符 = "<&>\\\\"; // 你好\n  a_b \t\n';
    const block = parseMarkdown('```' + language + '\n' + code + '```')[0];
    assert.equal(block.code, code); assert.equal(block.highlight.map(t => t.text).join(''), code);
  }
  assert.ok(parseMarkdown('```ts\nconst value = true;\n```')[0].highlight.some(t => t.kind === 'keyword'));
  assert.equal(parseMarkdown('    echo hello\n')[0].code, 'echo hello\n');
});
test('streaming an unfinished fence preserves code identity and existing block state through closure', () => {
  const prefix = '说明\n\n```python\n';
  let blocks = updateMarkdownBlocks([], parseMarkdown(prefix + 'print('));
  const paragraph = blocks[0], code = blocks[1], runs = paragraph.runs;
  for (const ending of ['print("你', 'print("你好")\n', 'print("你好")\n```', 'print("你好")\n```\n\n结束']) {
    blocks = updateMarkdownBlocks(blocks, parseMarkdown(prefix + ending));
    assert.equal(blocks[0], paragraph); assert.equal(blocks[0].runs, runs); assert.equal(blocks[1], code);
    assert.equal(code.highlight.map(t => t.text).join(''), code.code);
  }
  assert.equal(blocks.length, 3);
});
test('streamed text and equal-length replacements update observed messages without recreating their identity', () => {
  const first = { id: 'a', role: 'assistant', text: 'abc', time: '10:00' };
  let items = updateChatMessages([], [first]); const retained = items[0];
  items = updateChatMessages(items, [{ ...first, text: 'xyz' }, { ...first, id: 'b', text: 'next' }]);
  assert.equal(items[0], retained); assert.equal(items[0].text, 'xyz');
  items = updateChatMessages(items, [{ ...first, text: 'xyz123' }]); assert.equal(items.length, 1);
  assert.equal(items[0], retained); assert.equal(items[0].text, 'xyz123');
});
test('unsafe links and raw HTML are inert; images become explicit links and never load automatically', () => {
  const source = '<script>alert(1)</script>\n\n[x](javascript:alert(1)) [y](data:text/html,test) [z](file:///etc/passwd) ![图片](https://example.com/a.png)';
  const blocks = parseMarkdown(source);
  const links = blocks.flatMap(b => b.runs).filter(r => r.href);
  assert.deepEqual(links.map(r => r.href), ['https://example.com/a.png']);
  assert.ok(links[0].text.includes('图片')); assert.ok(plain(blocks).includes('<script>'));
});
test('incomplete Markdown and large content have readable lossless fallbacks', () => {
  for (const value of ['**未结束', '[link](', '| a | b |\n| --', '```\n未结束', '😀'.repeat(1000), '['.repeat(10000)]) {
    assert.ok(parseMarkdown(value).length > 0);
  }
  const long = '*'.repeat(256001); assert.equal(parseMarkdown(long)[0].runs[0].text, long);
  const code = 'x\n'.repeat(20000); assert.equal(parseMarkdown('```js\n' + code)[0].code, code);
});
test('the checked-in bundled parser matches source output', async () => {
  const source = await fs.readFile(new URL('../../../entry/src/main/ets/vendor/chat-markdown/index.js', import.meta.url), 'utf8');
  const bundle = await import('data:text/javascript;base64,' + Buffer.from(source).toString('base64'));
  const example = '# 标题\n\n- **粗体**\n\n```bash\necho "你好"\n```\n\n|a|b|\n|-|-|\n|1|2|';
  assert.deepEqual(bundle.parseMarkdown(example), parseMarkdown(example));
});


test('streamed emphasis and paragraph tails replace incomplete runs without replacing stable blocks', () => {
  const source = '**修复**\n\n- \x60/model\x60 和 \x60/thinking\x60 选择器中的自定义保存键位失效\n' +
    '- **扩展 UI prompt 事件**：保留同一个段落的后续文字\n' +
    '- **RPC \x60clear_queue\x60**：清空排队消息\n\n## 完整标题 — 2026-09-14';
  let states = [], retained;
  for (let length = 3; length <= source.length + 2; length += 3) {
    const prefix = source.slice(0, length);
    const prior = new Map(states.map(block => [block.id, block]));
    states = updateMarkdownBlocks(states, parseMarkdown(prefix));
    if (!retained) retained = states[0];
    assert.equal(states[0], retained);
    for (const block of states) if (prior.has(block.id)) assert.equal(block, prior.get(block.id));
  }
  assert.deepEqual(states[0].runs.map(run => [run.text, run.bold]), [['修复', true]]);
  assert.deepEqual(states.map(block => block.runs.map(run => run.text).join('')), [
    '修复', '/model 和 /thinking 选择器中的自定义保存键位失效',
    '扩展 UI prompt 事件：保留同一个段落的后续文字', 'RPC clear_queue：清空排队消息',
    '完整标题 — 2026-09-14'
  ]);
});
