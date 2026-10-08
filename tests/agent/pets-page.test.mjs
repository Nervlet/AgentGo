import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';

const source = readFileSync(new URL('../../entry/src/main/ets/features/task-status/components/PetsPage.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'PetsPage');
function harness() {
  const calls = [];
  const dependencies = {
    '../../../app/TaskPetRuntime': {
      initialTaskPetState: () => ({ supported: true, configured: false, active: false, visible: false, busy: false, error: '' }),
      TaskPetRuntime: { show: () => calls.push('show'), hide: () => calls.push('hide') }
    },
    '../../../core/application/TaskSurfaceModels': { emptyTaskSurface: () => ({ primary: {} }) },
    '../../../shared/model/ComponentMetrics': loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets')
  };
  const module = { exports: {} };
  runInNewContext(compiled, { exports: module.exports, Scroller: class {}, require: name => {
    assert.ok(name in dependencies, 'Map native dependency: ' + name); return dependencies[name];
  } });
  return { page: new module.exports.PetsPage(), calls };
}

test('pet preview does not request a floating window, and unavailable builds cannot enable it', () => {
  const { page, calls } = harness();
  assert.equal(page.status(), '暂未开放'); page.previewState = 'tool';
  for (const width of [390, 1050, 390]) { page.viewportWidth = width; page.setEnabled(true); }
  assert.equal(page.previewState, 'tool'); assert.deepEqual(calls, []);
  page.pet.configured = true; page.pet.supported = false;
  assert.equal(page.status(), '系统不支持'); page.setEnabled(true); assert.deepEqual(calls, []);
});

test('pet switch respects pending operations and distinguishes a collapsed active window from a disabled one', () => {
  const { page, calls } = harness(); page.pet.configured = true;
  page.setEnabled(false); assert.deepEqual(calls, []);
  page.setEnabled(true); assert.deepEqual(calls, ['show']);
  page.pet.busy = true; page.setEnabled(true); page.setEnabled(false); assert.deepEqual(calls, ['show']);
  page.pet.busy = false; page.pet.active = true; page.pet.visible = false;
  assert.equal(page.status(), '已收起'); page.setEnabled(true); assert.deepEqual(calls, ['show']);
  page.setEnabled(false); assert.deepEqual(calls, ['show', 'hide']);
});
