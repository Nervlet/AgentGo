import { MarkdownRow } from '../../../vendor/chat-markdown/index';

export interface MarkdownTableColumn { minimum: number; preferred: number; flexible: boolean; }

function textWidth(text: string): number {
  let width = 0;
  for (const character of text) width += (character.codePointAt(0) ?? 0) > 255 ? 14 : 8.5;
  return width;
}

/** Content is measured once per table revision, never again while dragging the divider. */
export function markdownTableColumns(rows: MarkdownRow[]): MarkdownTableColumn[] {
  const count = rows.reduce((value: number, row: MarkdownRow): number => Math.max(value, row.cells.length), 0);
  const columns: MarkdownTableColumn[] = [];
  for (let index = 0; index < count; index++) {
    let natural = 0;
    let word = 0;
    for (const row of rows) {
      const text = row.cells[index]?.runs.map(run => run.text).join('') ?? '';
      // Cap the sample: huge cells must not make a small layout operation expensive.
      const sample = text.slice(0, 2048);
      for (const line of sample.split('\n')) natural = Math.max(natural, textWidth(line));
      for (const token of sample.split(/[\s/\\]+/)) word = Math.max(word, textWidth(token));
    }
    const preferred = Math.max(64, Math.min(360, natural + 18));
    const flexible = preferred > 112;
    columns.push({ minimum: flexible ? Math.min(preferred, Math.max(140, Math.min(220, word + 18))) : preferred,
      preferred, flexible });
  }
  return columns;
}

/** Short columns keep their intrinsic width; prose shares the remaining space. */
export function markdownTableWidths(columns: MarkdownTableColumn[], available: number, fontScale: number): number[] {
  const scale = Number.isFinite(fontScale) ? Math.max(0.8, Math.min(2, fontScale)) : 1;
  const minimum = columns.reduce((sum: number, column: MarkdownTableColumn): number => sum + (column.minimum - 16) * scale + 16, 0);
  const preferred = columns.reduce((sum: number, column: MarkdownTableColumn): number => sum + (column.preferred - 16) * scale + 16, 0);
  const target = Math.max(minimum, Number.isFinite(available) ? available : 0);
  if (target < preferred) {
    const ratio = (target - minimum) / Math.max(1, preferred - minimum);
    return columns.map((column: MarkdownTableColumn): number => (column.minimum - 16 + (column.preferred - column.minimum) * ratio) * scale + 16);
  }
  const flexible = columns.reduce((sum: number, column: MarkdownTableColumn): number => sum + (column.flexible ? column.preferred : 0), 0);
  return columns.map((column: MarkdownTableColumn): number => (column.preferred - 16) * scale + 16 +
    (column.flexible && flexible > 0 ? (target - preferred) * column.preferred / flexible : 0));
}
