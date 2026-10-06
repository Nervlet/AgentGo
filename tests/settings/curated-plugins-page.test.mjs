import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
const source = readFileSync(new URL('../../entry/src/main/ets/features/settings/components/CuratedPluginsPanel.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'CuratedPluginsPanel');
function fixture() {
  const calls = []; let release;
  const result = { exports: {} }, runtime = { subscribe: () => () => {},
    status: async (id, target) => { if (target === 'old') await new Promise(resolve => release = resolve); return { id, revision: '1', version: '', compatible: true, message: '', state: 'not-installed', target }; },
    install: async (...args) => calls.push(args) };
  runInNewContext(compiled, { exports: result.exports, setTimeout, clearTimeout,
    require(name) { assert.equal(name, '../../../core/plugins/CuratedPluginRuntime'); return { CuratedPluginRuntime: runtime }; } });
  const page = new result.exports.CuratedPluginsPanel(); page.active = true;
  return { page, runtime, calls, unblock: () => release?.() };
}
test('selected host survives resizing; deleted hosts clear state and stale responses cannot replace the new target', async () => {
  const h = fixture(); h.page.hosts = [{ id: 'new', name: 'Server' }]; h.page.target = 'new'; await h.page.refresh();
  for (const width of [320, 1200, 680, 320]) h.page.viewportWidth = width;
  assert.equal(h.page.target, 'new'); assert.equal(h.page.states.length, 2);
  // Hold both old-host reads, then switch to another host before they complete.
  const releases = [];
  h.runtime.status = async (id, target) => { if (target === 'old') await new Promise(resolve => releases.push(resolve)); return { id, target, revision: '1', version: '', state: 'not-installed' }; };
  h.page.hosts = [{ id: 'old', name: 'Old' }, { id: 'new', name: 'New' }]; h.page.target = 'old';
  const stale = h.page.refresh(); h.page.select(1); await new Promise(setImmediate);
  releases.forEach(resolve => resolve()); await stale;
  assert.equal(h.page.target, 'new'); assert.ok(h.page.states.every(state => state.target === 'new'));
  h.page.hosts = []; h.page.hostsChanged(); assert.equal(h.page.target, ''); assert.equal(h.page.states.length, 0);
  h.page.aboutToDisappear();
});
