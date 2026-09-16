import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const { markdownTableColumns, markdownTableWidths } = loadEts('entry/src/main/ets/features/chat/model/MarkdownTableLayout.ets');
const rows = values => values.map(cells => ({ cells: cells.map(text => ({ runs: [{ text }] })) }));
const sum = widths => widths.reduce((a, b) => a + b, 0);
const sample = rows([['位置', '大小', '说明'], ['~/Library/Metadata/CoreSpotlight', '275M', 'Spotlight 索引，可重建（重建会重新扫描）'], ['~/Library/Caches/com.apple.callintelligenced', '301M', '通话智能缓存']]);

test('short numeric columns keep space for paths and descriptions at desktop and split widths', () => {
  const columns = markdownTableColumns(sample);
  for (const available of [336, 420, 692, 1100]) {
    const widths = markdownTableWidths(columns, available, 1);
    assert.ok(widths[1] <= 80); assert.ok(widths[0] > widths[1] * 2); assert.ok(widths[2] > widths[1] * 2);
    assert.ok(widths.every((value, index) => value >= columns[index].minimum));
    assert.ok(sum(widths) >= available - 0.01);
  }
});

test('narrow tables overflow horizontally instead of breaking words into very short fragments', () => {
  const columns = markdownTableColumns(sample), widths = markdownTableWidths(columns, 240, 1);
  assert.ok(sum(widths) > 240); assert.ok(widths[0] >= 160); assert.ok(widths[2] >= 140);
});

test('font scaling preserves readable minimums without increasing the compact numeric column disproportionately', () => {
  const columns = markdownTableColumns(sample);
  for (const scale of [12 / 14, 1, 20 / 14]) {
    const widths = markdownTableWidths(columns, 480, scale);
    assert.equal(widths[1], (columns[1].preferred - 16) * scale + 16);
    assert.ok(widths.every((width, index) => width >= (columns[index].minimum - 16) * scale + 16));
  }
});

test('streamed, uneven, empty and large tables have finite bounded column metrics', () => {
  assert.equal(markdownTableWidths(markdownTableColumns([]), 400, 1).length, 0);
  const incomplete = rows([['列'], ['中文', 'second'], ['', 'x'.repeat(100000)]]);
  const columns = markdownTableColumns(incomplete); assert.equal(columns.length, 2);
  assert.ok(columns.every(column => column.preferred <= 360));
  for (const available of [0, NaN, Infinity, 320, 1200]) assert.ok(markdownTableWidths(columns, available, 1).every(width => Number.isFinite(width) && width > 0));
  const compact = markdownTableWidths(markdownTableColumns(rows([['A','B'],['1','2']])), 1000, 1);
  assert.ok(sum(compact) < 200);
});


test('fixed cell padding stays intact at small fonts so four-character labels fit on one line', () => {
  const columns = markdownTableColumns(rows([['', '最初', '现在'], ['可用空间', '31G', '92G'], ['累计回收', '', '约 61G']]));
  for (const scale of [12 / 14, 1, 20 / 14]) {
    const widths = markdownTableWidths(columns, 700, scale);
    assert.ok(widths[0] - 16 >= 4 * 14 * scale);
    assert.ok(sum(widths) < 350, 'compact tables keep their own width instead of an empty full-width frame');
  }
});


test('path column minimum accommodates a monospace filename segment at small font sizes', () => {
  const name = 'ai.opencode.desktop';
  const columns = markdownTableColumns(rows([['位置', '大小', '说明'], ['~/Library/Application Support/' + name, '24K', '桌面版已卸载']]));
  const widths = markdownTableWidths(columns, 280, 12 / 14);
  assert.ok(widths[0] - 16 >= name.length * 14 * 0.6 * 12 / 14);
});
