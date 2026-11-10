import test from 'node:test';
import assert from 'node:assert/strict';
import { MAX_LINE, countLongLines, compareLongLines, scanLongLines, lineLengthBaseline } from '../../scripts/check-line-length.mjs';

test('long ArkTS lines may only decrease per file', () => {
  assert.equal(countLongLines('short\n' + 'x'.repeat(MAX_LINE) + '\n' + 'x'.repeat(MAX_LINE + 1)), 1);
  assert.deepEqual(compareLongLines({ a: 2, b: 1 }, { a: 2 }), ['b: 0 -> 1']);
  assert.deepEqual(compareLongLines({ a: 1 }, { a: 2, gone: 3 }), []);
  assert.deepEqual(compareLongLines(scanLongLines(), lineLengthBaseline()), []);
});
