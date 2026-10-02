import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';

const source = readFileSync(new URL('../../entry/src/main/ets/features/task-status/components/TaskSurfacePage.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'TaskSurfacePage');
const plain = value => JSON.parse(JSON.stringify(value));
const surfaces = loadEts('entry/src/main/ets/core/application/TaskSurfaceModels.ets', {
  '../workspace/WorkbenchModels': loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets'),
  '../workspace/SessionActivity': loadEts('entry/src/main/ets/core/workspace/SessionActivity.ets')
});
function harness() {
  const cards = [{ formId: '11', list: 'recent', dimension: 2 }, { formId: '22', list: 'pinned', dimension: 3 }];
  const state = { fail: false, saves: [], wants: [] };
  const dependencies = {
    '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion: 26 } },
    '@kit.FormKit': { formInfo: { FormParam: { NAME_KEY: 'formName', DIMENSION_KEY: 'dimension', MODULE_NAME_KEY: 'moduleName' } },
      formProvider: { openFormManager: want => state.wants.push(plain(want)) } },
    '@kit.PerformanceAnalysisKit': { hilog: { info() {}, warn() {} } },
    '../../../app/TaskSurfaceRuntime': { TaskSurfaceRuntime: { cards: () => cards,
      setList: (id, list) => { if (state.fail) throw Error('存储失败'); state.saves.push([id, list]); cards.find(card => card.formId === id).list = list; } } },
    '../../../app/TaskPetRuntime': { initialTaskPetState: () => ({}) },
    '../../../core/application/TaskSurfaceModels': surfaces,
    '../../../shared/model/ComponentMetrics': loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets')
  };
  const module = { exports: {} };
  runInNewContext(compiled, { exports: module.exports, Scroller: class { scrollTo() {} }, require: name => {
    assert.ok(name in dependencies, 'Map native dependency: ' + name); return dependencies[name];
  } });
  const page = new module.exports.TaskSurfacePage();
  page.getUIContext = () => ({ getHostContext: () => ({ applicationInfo: { name: 'com.nervlet.agentgo' } }) });
  page.aboutToAppear(); return { page, state, cards };
}

test('failed per-card edits keep their selection and error through live refresh and retry independently', () => {
  const { page, state, cards } = harness(); page.selectCard('11');
  page.draft = { formId: '11', list: 'pinned', error: '' }; state.fail = true; page.saveContent();
  assert.equal(page.draft.error, '存储失败'); assert.equal(cards[0].list, 'recent');
  page.reloadCards(); page.aboutToAppear(); assert.equal(page.draft.list, 'pinned'); assert.equal(page.draft.error, '存储失败');
  state.fail = false; page.saveContent(); assert.equal(page.draft.error, '');
  assert.deepEqual(state.saves, [['11', 'pinned']]); assert.equal(cards[1].list, 'pinned');
  page.selectCard('22'); page.draft.list = 'recent'; page.saveContent();
  assert.equal(cards[0].list, 'pinned'); assert.equal(cards[1].list, 'recent');
});

test('native edit selects the exact owned card while new-card publication uses the selected size', () => {
  const { page, state } = harness(); page.selectedTab = 'pet'; page.editingFormId = '22'; page.editRequested();
  assert.equal(page.selectedTab, 'cards');
  assert.equal(page.draft.formId, '22'); assert.equal(page.dimension(), 3); assert.equal(page.editingFormId, '');
  page.editingFormId = 'removed'; page.editRequested(); assert.equal(page.draft.formId, '22'); assert.match(page.cardError, /移除/);
  page.selectCard(''); page.draft.list = 'pinned'; page.previewDimension = 3; page.openCardManager();
  assert.equal(state.wants[0].parameters.dimension, 3); assert.equal(state.wants[0].parameters.moduleName, 'entry');
  assert.equal('moduleName' in state.wants[0], false); assert.equal(state.wants[0].parameters.formName, 'PinnedTaskCard');
  assert.deepEqual(plain(page.contentOptions()).map(item => item.value), ['已置顶', '最近会话']);
});
