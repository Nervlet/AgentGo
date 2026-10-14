import { LanguageRuntime } from '../app/LanguageRuntime';
import { Want } from '@kit.AbilityKit';
import { FormExtensionAbility, formBindingData, formInfo, formProvider } from '@kit.FormKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { TaskSurfaceStore } from '../core/application/TaskSurfaceStore';
import { taskSurfaceFormData, TaskSurfaceFormBinding } from '../core/application/TaskSurfaceModels';

/** The form process reads cached display data. It never initializes SSH, credentials or model accounts. */
export default class TaskFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    LanguageRuntime.configureForm(this.context);
    const store = new TaskSurfaceStore(this.context.filesDir);
    const id = want.parameters?.[formInfo.FormParam.IDENTITY_KEY];
    const requestedDimension = Number(want.parameters?.[formInfo.FormParam.DIMENSION_KEY]);
    const list = want.parameters?.[formInfo.FormParam.NAME_KEY] === 'PinnedTaskCard' ? 'pinned' : 'recent';
    const dimension = requestedDimension === formInfo.FormDimension.Dimension_2_4 ?
      formInfo.FormDimension.Dimension_2_4 : formInfo.FormDimension.Dimension_2_2;
    if (typeof id === 'string' && /^[0-9]{1,32}$/.test(id)) {
      try { store.registerForm(id, dimension, want.parameters?.[formInfo.FormParam.TEMPORARY_KEY] === true,
        store.forms().includes(id) ? undefined : list); }
      catch (_) { hilog.warn(0x0000, 'AgentGoTaskSurface', 'Could not register task card'); }
    }
    const formId = typeof id === 'string' && /^[0-9]{1,32}$/.test(id) ? id : '';
    const cardList = formId ? store.formSettings(formId).list : list;
    const data: TaskSurfaceFormBinding = { card: taskSurfaceFormData(store.read(), Date.now(), dimension, cardList, formId) };
    return formBindingData.createFormBindingData(data);
  }
  onCastToNormalForm(formId: string): void {
    try { new TaskSurfaceStore(this.context.filesDir).registerForm(formId, undefined, false); this.onUpdateForm(formId); }
    catch (_) { hilog.warn(0x0000, 'AgentGoTaskSurface', 'Could not register persistent task card'); }
  }
  onUpdateForm(formId: string): void {
    LanguageRuntime.configureForm(this.context);
    const store = new TaskSurfaceStore(this.context.filesDir);
    const card = store.formSettings(formId);
    const data: TaskSurfaceFormBinding = { card: taskSurfaceFormData(store.read(), Date.now(), card.dimension, card.list, formId) };
    formProvider.updateForm(formId, formBindingData.createFormBindingData(data))
      .catch(() => { hilog.warn(0x0000, 'AgentGoTaskSurface', 'Could not refresh task card'); });
  }
  onRemoveForm(formId: string): void {
    try { new TaskSurfaceStore(this.context.filesDir).removeForm(formId); }
    catch (_) { hilog.warn(0x0000, 'AgentGoTaskSurface', 'Could not remove task card registration'); }
  }
}
