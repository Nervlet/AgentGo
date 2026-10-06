import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const { localClockTime } = loadEts('entry/src/main/ets/shared/model/ClockTime.ets');

const localTime = value => {
  const date = new Date(value);
  return date.getHours().toString().padStart(2, '0') + ':' + date.getMinutes().toString().padStart(2, '0');
};

test('UTC event and history timestamps render on the device clock, never as a raw UTC slice', () => {
  for (const iso of ['2026-09-13T09:20:30.000Z', '2026-10-06T23:59:59.999Z', '2026-01-01T00:00:00Z']) {
    assert.equal(localClockTime(iso), localTime(iso), iso);
  }
  // The remote writes UTC; a raw slice would be wrong by the whole zone offset outside UTC.
  const iso = '2026-09-13T09:20:30.000Z';
  if (new Date(iso).getTimezoneOffset() !== 0) assert.notEqual(localClockTime(iso), iso.slice(11, 16));
});

test('explicit offsets follow the same local rendering and hidden seconds stay stable', () => {
  assert.equal(localClockTime('2026-09-13T09:20:30+08:00'), localTime('2026-09-13T09:20:30+08:00'));
  assert.equal(localClockTime('2026-09-13T09:20:59.999Z'), localClockTime('2026-09-13T09:20:00.000Z'));
});

test('empty or unparsable timestamps hide the label instead of leaking string fragments', () => {
  for (const value of ['', '   ', 'not-a-time', '0000-00-00T00:00:00Z']) {
    assert.equal(localClockTime(value), '', JSON.stringify(value));
  }
});
