import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { zoomHarness } from '../helpers/app-zoom-harness.mjs';

const source = readFileSync(new URL('../../entry/src/main/ets/shared/components/WorkbenchIcon.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'WorkbenchIcon');

function iconHarness(density) {
  const exports = {}, listeners = new Set();
  runInNewContext(compiled, { exports, $r: value => value });
  const icon = new exports.WorkbenchIcon();
  icon.getUIContext = () => ({
    vp2px: value => value * density(),
    getUIObserver: () => ({
      on(event, listener) { assert.equal(event, 'densityUpdate'); listeners.add(listener); },
      off(event, listener) { assert.equal(event, 'densityUpdate'); listeners.delete(listener); }
    })
  });
  icon.aboutToAppear();
  return { icon, listeners, changed() { for (const listener of listeners) listener(); } };
}

test('an already mounted glyph and its stroke follow density-only zoom changes in both directions', () => {
  const window = zoomHarness();
  const h = iconHarness(window.density);
  const glyph = h.icon.glyphPath();
  for (const percent of [80, 100, 140, 85, 100]) {
    window.runtime.preview(percent); h.changed();
    const expectedPixels = h.icon.iconSize * window.systemDensity() * percent / 100;
    assert.ok(Math.abs(24 * h.icon.pathScale() - expectedPixels) < 1e-8);
    assert.ok(Math.abs(h.icon.strokeWidth * h.icon.pathScale() - expectedPixels * 1.7 / 24) < 1e-8);
    assert.equal(h.icon.glyphPath(), glyph);
  }
});

test('icons use their own UI context on mount, fold and size changes and detach their observer', () => {
  const window = zoomHarness({ stored: '80' });
  const main = iconHarness(window.density), otherWindow = iconHarness(() => 2);
  for (const size of [12, 18, 24, 32]) {
    main.icon.iconSize = size;
    assert.ok(Math.abs(24 * main.icon.pathScale() - size * window.density()) < 1e-8);
  }
  window.changeDisplay(2); main.changed();
  assert.equal(24 * main.icon.pathScale(), 32 * 1.6);
  assert.equal(24 * otherWindow.icon.pathScale(), 18 * 2);
  main.icon.aboutToDisappear();
  assert.equal(main.listeners.size, 0);
  window.runtime.preview(140); main.changed();
  assert.equal(main.icon.density, 1.6);
  main.icon.aboutToAppear();
  assert.equal(main.listeners.size, 1);
  assert.equal(main.icon.density, 2.8);
});
