import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { terminalPaneHarness } from '../helpers/terminal-pane-harness.mjs';
const { PinchTracker: TerminalPinchTracker } = loadEts('entry/src/main/ets/shared/model/PinchTracker.ets');
const points = (radius = 50, x = 100, y = 100) => [
  { id: 3, x: x - radius, y }, { id: 7, x: x + radius, y }
];
function downTwo(h) {
  const p = points();
  for (let count = 1; count <= 2; count++) h.touch('down', p.slice(0, count), [p[count - 1]]);
}

test('single-finger motion passes through; two contacts need a meaningful separation change', () => {
  const single = new TerminalPinchTracker();
  for (const radius of [50, 80, 100]) {
    const result = single.update(points(radius).slice(0, 1));
    assert.equal(result.phase, 'none'); assert.equal(result.consume, false);
  }
  const tracker = new TerminalPinchTracker();
  assert.equal(tracker.update(points()).consume, true);
  assert.equal(tracker.update(points(54)).phase, 'none');
  const start = tracker.update(points(60)); assert.equal(start.phase, 'start'); assert.equal(start.scale, 1.2);
  const update = tracker.update(points(30)); assert.equal(update.phase, 'update'); assert.equal(update.scale, 0.6);
});

test('two-finger translation and contact order changes do not zoom, and scale never compounds', () => {
  const tracker = new TerminalPinchTracker(); tracker.update(points());
  assert.equal(tracker.update(points(50, 800, 400).reverse()).phase, 'none');
  for (let i = 0; i < 20; i++) assert.equal(tracker.update(points(75, 800, 400).reverse()).scale, 1.5);
});

test('lifting, replacing or adding a contact ends once and waits until all fingers are released', () => {
  for (const changed of [points().slice(0, 1), points().map((p, i) => i === 0 ? { ...p, id: 100 } : p), [...points(), { id: 100, x: 100, y: 100 }]]) {
    const tracker = new TerminalPinchTracker(); tracker.update(points()); tracker.update(points(75));
    assert.equal(tracker.update(changed).phase, 'end');
    assert.equal(tracker.update(points(100)).phase, 'none');
    assert.equal(tracker.update([]).phase, 'none');
    tracker.update(points()); assert.equal(tracker.update(points(25)).phase, 'start');
  }
  const tracker = new TerminalPinchTracker(); tracker.update([...points(), { id: 100, x: 100, y: 100 }]);
  assert.equal(tracker.update(points(100)).phase, 'none', 'a three-finger sequence cannot silently become a pinch');
});

test('invalid coordinates and collapsed contact geometry cannot produce an invalid scale', () => {
  const tracker = new TerminalPinchTracker(); tracker.update(points());
  for (const p of [points(0), points(NaN), points(Infinity)]) assert.equal(tracker.update(p).phase, 'none');
  const update = tracker.update(points(75)); assert.equal(update.phase, 'start'); assert.equal(update.scale, 1.5);
});

test('raw native touch sequence drives real font preview, then saves once on Up', () => {
  const h = terminalPaneHarness(); downTwo(h);
  assert.equal(h.pane.fontPinching, false); assert.equal(h.calls.saves.length, 0);
  assert.equal(h.touch('move', points(75)), true); h.flushFrames();
  assert.equal(h.pane.fontPinching, true); assert.equal(h.previews().at(-1).fontSize, 21);
  h.touch('move', points(25)); h.flushFrames(); assert.equal(h.previews().at(-1).fontSize, 8);
  // Up can include the released point in touches; it must not count as a second contact.
  h.touch('up', points(25), [points(25)[0]]);
  assert.equal(h.saved().fontSize, 8); assert.equal(h.calls.saves.length, 1); assert.equal(h.pane.fontPinching, false);
  assert.equal(h.touch('move', points(100).slice(1)), true);
  h.touch('up', [], points(100).slice(1)); assert.equal(h.calls.saves.length, 1);
  assert.equal(h.touch('down', [points()[0]]), true, 'terminal Down must not reach the App font scaler');
});

test('single-finger taps and drags plus two-finger translation never change font preferences', () => {
  const h = terminalPaneHarness();
  assert.equal(h.touch('down', points().slice(0, 1)), true);
  assert.equal(h.touch('move', points(75).slice(0, 1)), true);
  assert.equal(h.touch('up', [], points(75).slice(0, 1)), true);
  downTwo(h); h.touch('move', points(50, 600, 400)); h.touch('up', [], points()); h.flushFrames();
  assert.equal(h.pane.fontPinching, false); assert.equal(h.calls.saves.length, 0); assert.equal(h.previews().length, 0);
});

test('native Up with only remaining contacts and touch cancellation both save the latest size', () => {
  for (const end of [h => h.touch('up', points(75).slice(1), [points(75)[0]]), h => h.touch('cancel', points(75))]) {
    const h = terminalPaneHarness(); downTwo(h); h.touch('move', points(75)); end(h); h.flushFrames();
    assert.equal(h.saved().fontSize, 21); assert.equal(h.calls.saves.length, 1);
  }
});

test('external settings cancel the raw sequence until release; foreground loss can recover on a fresh Down', () => {
  const h = terminalPaneHarness(); downTwo(h); h.touch('move', points(75));
  h.pane.appearance = { fontId: 'hack', fontSize: 10 }; h.pane.syncAppearance();
  h.touch('move', points(100)); h.flushFrames();
  assert.equal(h.previews().at(-1).fontSize, 10); assert.equal(h.calls.saves.length, 0);
  h.touch('up', [], points());
  downTwo(h); h.touch('move', points(100)); h.pane.foreground = false; h.pane.onForegroundChanged();
  assert.equal(h.saved().fontSize, 20);
  h.pane.foreground = true; h.pane.onForegroundChanged();
  downTwo(h); h.touch('move', points(25)); h.touch('up', [], points(25));
  assert.equal(h.saved().fontSize, 10);
});
