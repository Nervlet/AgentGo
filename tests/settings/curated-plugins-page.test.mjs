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
    status: async (id, target) => { if (target === 'old') await new Promise(resolve => release = resolve); return { id, revision: '1', installed: false, message: '', state: 'not-installed', target }; },
    install: async (...args) => calls.push(args) };
  runInNewContext(compiled, { exports: result.exports, setTimeout, clearTimeout,
    require(name) {
      if (name === '../../../core/application/ApplicationIntegrations') return { ApplicationIntegrations: {
        installPlugin: (...args) => runtime.install(...args), configurePlugin: (...args) => runtime.save(...args) } };
      assert.equal(name, '../../../core/application/PluginService');
      return { PluginService: { subscribe: runtime.subscribe, get: async (id, target) => ({ curated: await runtime.status(id, target) }) } };
    } });
  const page = new result.exports.CuratedPluginsPanel(); page.active = true;
  return { page, runtime, calls, unblock: () => release?.() };
}
test('selected host survives resizing; deleted hosts clear state and stale responses cannot replace the new target', async () => {
  const h = fixture(); h.page.hosts = [{ id: 'new', name: 'Server' }]; h.page.target = 'new'; await h.page.refresh();
  for (const width of [320, 1200, 680, 320]) h.page.viewportWidth = width;
  assert.equal(h.page.target, 'new'); assert.equal(h.page.states.length, 2);
  // Hold both old-host reads, then switch to another host before they complete.
  const releases = [];
  h.runtime.status = async (id, target) => { if (target === 'old') await new Promise(resolve => releases.push(resolve)); return { id, target, revision: '1', installed: false, state: 'not-installed' }; };
  h.page.hosts = [{ id: 'old', name: 'Old' }, { id: 'new', name: 'New' }]; h.page.target = 'old';
  const stale = h.page.refresh(); h.page.select(1); await new Promise(setImmediate);
  releases.forEach(resolve => resolve()); await stale;
  assert.equal(h.page.target, 'new'); assert.ok(h.page.states.every(state => state.target === 'new'));
  h.page.hosts = []; h.page.hostsChanged(); assert.equal(h.page.target, ''); assert.equal(h.page.states.length, 0);
  h.page.aboutToDisappear();
});
test('browser engine wait exposes the owning conversations and opens the selected host task without keeping stale actions', () => {
  const h = fixture(), opened = [];
  h.page.target = 'selected-host'; h.page.tasks = [{ id: 'phone-task', title: '手机上的浏览器任务' }];
  const blocker = { sessionId: 'phone-task', title: 'phone-task' };
  h.page.states = [{ id: 'browser-use', state: 'waiting', message: '等待浏览器任务结束', blockingSessions: [blocker] }];
  h.page.onOpenTask = (...args) => opened.push(args);
  assert.equal(h.page.label('browser-use'), '等待浏览器任务结束');
  assert.equal(h.page.blockerTitle(blocker), '手机上的浏览器任务');
  assert.equal(h.page.blockers('web-access').length, 0);
  h.page.openBlocker('phone-task'); assert.deepEqual(opened, [['selected-host', 'phone-task']]);
  h.page.states = []; h.page.openBlocker('phone-task'); assert.equal(opened.length, 1);
});

test('plugin labels and actions describe installation and enablement without versions', () => {
  const h = fixture();
  for (const [state, label, action] of [
    [{ installed: false, enabled: false, state: 'not-installed', message: '' }, '未安装', '安装'],
    [{ installed: true, enabled: true, state: 'ready', message: '' }, '已启用', ''],
    [{ installed: true, enabled: false, state: 'disabled', message: '' }, '已停用', ''],
    [{ installed: true, enabled: true, state: 'installing', message: '正在安装依赖' }, '正在安装依赖', ''],
    [{ installed: true, enabled: true, state: 'ready', message: '校验失败' }, '已启用', '重试'],
    [{ installed: false, enabled: false, state: 'interrupted', message: '安装被中断' }, '安装被中断', '重试']
  ]) {
    h.page.states = [{ id: 'web-access', ...state }];
    assert.equal(h.page.label('web-access'), label); assert.equal(h.page.action('web-access'), action);
  }
});

test('curated page submits installation and sandbox settings through the shared application commands', async () => {
  const h = fixture(); h.page.target = 'new'; await h.page.refresh();
  await h.page.install('web-access'); assert.deepEqual(h.calls[0], ['web-access', 'new', '1']);
  h.runtime.save = async (...args) => { h.calls.push(args); };
  await h.page.configure('browser-use', false, true);
  assert.equal(h.calls[1][0], 'browser-use'); assert.equal(h.calls[1][1], 'new');
  assert.equal(h.calls[1][2].enabled, false); assert.equal(h.calls[1][2].noSandbox, true); assert.equal(h.calls[1][3], '1');
  h.page.aboutToDisappear();
});
