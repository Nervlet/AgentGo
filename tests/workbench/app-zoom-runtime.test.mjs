import assert from 'node:assert/strict';
import { test } from 'node:test';
import { zoom, zoomHarness } from '../helpers/app-zoom-harness.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';

test('zoom has bounded 5% steps and rejects non-finite or unsupported native density', () => {
  assert.deepEqual([0.1, 0.8, 1, 1.2, 1.5, 100].map(s => zoom.scaledAppZoom(100, s)), [80, 80, 100, 120, 140, 140]);
  for (const value of [NaN, Infinity, 0, -1]) assert.equal(zoom.scaledAppZoom(100, value), 100);
  for (const value of [79, 141, 102, '100', NaN]) assert.equal(zoom.validAppZoom(value), false);
  assert.equal(zoom.appZoomDensity(2.75, 120), 3.3);
  assert.throws(() => zoom.appZoomDensity(4, 140));
});

test('window zoom scales vp dimensions together and changes responsive layout without replacing content', () => {
  const h = zoomHarness();
  const layout = loadEts('entry/src/main/ets/app/navigation/WorkbenchLayout.ets');
  const pixels = 2400, density = h.density();
  assert.equal(layout.canDockWorkbenchProjects(pixels / density), true);
  h.runtime.preview(120);
  assert.equal(h.density(), density * 1.2);
  assert.equal(layout.canDockWorkbenchProjects(pixels / h.density()), false);
  for (const vp of [14, 20, 44, 192]) assert.ok(Math.abs(vp * h.density() - vp * density * 1.2) < 1e-10);
  assert.equal(h.writes.length, 0);
  h.runtime.commitPreview(); h.runtime.commitPreview(); assert.deepEqual(h.writes, ['120']);
  assert.deepEqual(h.densities.at(-1), [3.3, true]);
});

test('repeated changes use system density and 100% restores following the system', () => {
  const h = zoomHarness({ stored: '120' });
  h.runtime.preview(140); h.runtime.preview(120); assert.equal(h.density(), 3.3);
  h.changeDensity(2); assert.equal(h.density(), 2.4); assert.equal(h.runtime.percent(), 120);
  h.changeDisplay(2.5); assert.equal(h.density(), 3); assert.equal(h.runtime.percent(), 120);
  h.runtime.save(100); assert.equal(h.density(), 2.5); assert.deepEqual(h.densities.at(-1), [-1, true]);
  assert.equal(h.saved(), '100');
  h.runtime.detach(); assert.equal(h.listeners.size, 0); assert.equal(h.displayListeners.size, 0);
});

test('failed persistence keeps the visible preview for retry; failed native calls do not publish a fake zoom', () => {
  const h = zoomHarness({ stored: '100' }); h.fail(true);
  assert.throws(() => h.runtime.save(120), /disk full/);
  assert.equal(h.runtime.percent(), 120); assert.equal(h.saved(), '100');
  h.fail(false); h.runtime.commitPreview(); assert.equal(h.saved(), '120');
  h.failNative(true); assert.throws(() => h.runtime.preview(130), /native failure/);
  assert.equal(h.runtime.percent(), 120); assert.equal(h.storage.get('appZoomPercent'), 120);
});

test('older system capability, invalid stored data and density limits leave existing settings intact', () => {
  const old = zoomHarness({ api: 12 }); assert.equal(old.storage.get('appZoomAvailable'), false);
  assert.equal(old.densities.length, 0); assert.throws(() => old.runtime.preview(120));
  const api15 = zoomHarness({ api: 15 }); api15.runtime.preview(120); assert.deepEqual(api15.densities.at(-1), [3.3, undefined]);
  for (const stored of ['{', 'null', '101', '{}']) {
    const h = zoomHarness({ stored }); assert.equal(h.runtime.percent(), 100); assert.equal(h.saved(), stored);
  }
  const h = zoomHarness({ stored: '140' }); h.changeDensity(3.5);
  assert.equal(h.runtime.percent(), 100); assert.equal(h.saved(), '140');
  assert.ok(h.storage.get('appZoomError'));
  const reopened = zoomHarness({ stored: '140', density: 3.5 });
  assert.equal(reopened.runtime.percent(), 100); assert.equal(reopened.storage.get('appZoomAvailable'), true);
  reopened.runtime.save(110); assert.equal(reopened.saved(), '110');
});
