import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const surface = loadEts('entry/src/main/ets/core/application/TaskSurfaceModels.ets', {
  '../workspace/WorkbenchModels': model,
  '../workspace/SessionActivity': loadEts('entry/src/main/ets/core/workspace/SessionActivity.ets')
});

test('native forms normalize to the supported size and preserve content on refresh', async () => {
  const ids = new Map(), updates = [], snapshot = surface.emptyTaskSurface();
  class Store {
    read() { return snapshot; }
    forms() { return [...ids.keys()]; }
    registerForm(id, dimension, temporary, list) {
      const old = ids.get(id) ?? { formId: id, dimension: 2, list: 'recent', temporary: false };
      ids.set(id, { ...old, dimension: dimension ?? old.dimension, temporary: temporary ?? old.temporary, list: list ?? old.list });
    }
    formDimension(id) { return ids.get(id) ?? 2; }
    formSettings(id) { return ids.get(id) ?? { formId: id, dimension: 2, list: 'recent', temporary: false }; }
    removeForm(id) { ids.delete(id); }
  }
  const { default: TaskFormAbility } = loadEts('entry/src/main/ets/forms/TaskFormAbility.ets', {
    '@kit.FormKit': {
      FormExtensionAbility: class {},
      formInfo: { FormParam: { IDENTITY_KEY: 'formId', DIMENSION_KEY: 'formDimension', TEMPORARY_KEY: 'temporary', NAME_KEY: 'formName' },
        FormDimension: { Dimension_2_2: 2, Dimension_2_4: 3 } },
      formBindingData: { createFormBindingData: data => data },
      formProvider: { updateForm: async (id, data) => updates.push({ id, data }) }
    },
    '@kit.PerformanceAnalysisKit': { hilog: { warn() {} } },
    '../app/LanguageRuntime': { LanguageRuntime: { configureForm() {} } },
    '../core/application/TaskSurfaceStore': { TaskSurfaceStore: Store },
    '../core/application/TaskSurfaceModels': surface
  });
  const ability = new TaskFormAbility(); ability.context = { filesDir: '/display-data' };
  const small = ability.onAddForm({ parameters: { formId: '11', formDimension: 2 } });
  const wide = ability.onAddForm({ parameters: { formId: '22', formDimension: 3, temporary: true, formName: 'PinnedTaskCard' } });
  assert.equal(small.card.dimension, 2); assert.equal(wide.card.dimension, 2);
  assert.equal(wide.card.formId, '22'); assert.equal(ids.get('22').temporary, true);
  snapshot.generatedAt = 10000; ability.onUpdateForm('22');
  await Promise.resolve();
  assert.equal(updates[0].id, '22'); assert.equal(updates[0].data.card.primary.title, zh('application_no_pinned_tasks_yet'));
  assert.equal(updates[0].data.card.dimension, 2);
  assert.equal(ids.get('22').list, 'pinned');
  ability.onCastToNormalForm('22'); assert.equal(ids.get('22').dimension, 2); assert.equal(ids.get('22').temporary, false);
  assert.equal(ids.get('22').list, 'pinned'); assert.equal(updates.at(-1).data.card.mode, 'pinned');
  ids.get('11').list = 'pinned';
  const restored = ability.onAddForm({ parameters: { formId: '11', formDimension: 2, formName: 'TaskStatusCard' } });
  assert.equal(restored.card.mode, 'pinned', "native recreation must preserve this card's edited list");
  ability.onRemoveForm('11'); assert.deepEqual([...ids.keys()], ['22']);
});
