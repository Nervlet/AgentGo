import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { TaskPetWindow } from '../core/application/TaskPetWindow';
import { TaskSurfaceRuntime } from './TaskSurfaceRuntime';

export interface TaskPetState { supported: boolean; configured: boolean; active: boolean; visible: boolean; busy: boolean; error: string; }
export function supportsTaskPet(api: number, hasCapability: boolean): boolean { return api >= 26 && hasCapability; }
export function initialTaskPetState(): TaskPetState {
  return { supported: supportsTaskPet(deviceInfo.sdkApiVersion, canIUse('SystemCapability.Window.SessionManager')),
    configured: false, active: false, visible: false, busy: false, error: '' };
}

/** The API 26 native module is never evaluated during startup or on an older system. */
export class TaskPetRuntime {
  private static context?: common.UIAbilityContext;
  private static adapter?: TaskPetWindow;
  private static foregroundActive: boolean = true;
  private static generation: number = 0;
  private static state: TaskPetState = initialTaskPetState();
  static configure(context: common.UIAbilityContext): void {
    TaskPetRuntime.context = context;
    const enabled = context.currentHapModuleInfo?.metadata?.some(item => item.name === 'agentgo.taskPet.enabled' && item.value === 'true') ?? false;
    TaskPetRuntime.state = { supported: TaskPetRuntime.state.supported, configured: enabled,
      active: false, visible: false, busy: false, error: '' };
    TaskPetRuntime.publish();
  }
  static foreground(active: boolean): void { TaskPetRuntime.foregroundActive = active; }
  static snapshot(): TaskPetState { return TaskPetRuntime.state; }
  private static publish(): void { AppStorage.setOrCreate('taskPetState', TaskPetRuntime.state); }
  private static update(active: boolean, visible: boolean, busy: boolean, error: string = ''): void {
    TaskPetRuntime.state = { supported: TaskPetRuntime.state.supported, configured: TaskPetRuntime.state.configured, active, visible, busy, error };
    TaskPetRuntime.publish(); TaskSurfaceRuntime.petVisibility(visible);
  }
  static async show(): Promise<void> {
    const current = TaskPetRuntime.state, context = TaskPetRuntime.context;
    if (current.busy || current.active) return;
    if (!current.supported || !context) { TaskPetRuntime.update(false, false, false, '当前系统不支持 pet 小窗，仍可使用桌面卡片'); return; }
    if (!current.configured) { TaskPetRuntime.update(false, false, false, '当前版本暂未开放 pet 小窗，仍可使用桌面卡片'); return; }
    if (!TaskPetRuntime.foregroundActive) { TaskPetRuntime.update(false, false, false, '请返回 App 后开启 pet 小窗'); return; }
    const generation = TaskPetRuntime.generation;
    TaskPetRuntime.update(false, false, true);
    try {
      const permissions: Permissions[] = ['ohos.permission.FLOAT_VIEW'];
      const result = await abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context, permissions);
      if (generation !== TaskPetRuntime.generation) return;
      if (result.authResults[0] !== abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) throw new Error('未获显示小窗授权，可以允许后重试');
      if (!TaskPetRuntime.foregroundActive) throw new Error('App 已退到后台，请返回后重试');
      const module = await import('../features/task-status/service/TaskPetWindow26');
      if (generation !== TaskPetRuntime.generation) return;
      TaskPetRuntime.adapter?.dispose();
      const adapter = new module.TaskPetWindow26(); TaskPetRuntime.adapter = adapter;
      await adapter.start(context, (active: boolean, visible: boolean): void => {
        if (generation === TaskPetRuntime.generation) TaskPetRuntime.update(active, visible, false);
      });
    } catch (error) {
      if (generation !== TaskPetRuntime.generation) return;
      TaskPetRuntime.adapter?.dispose(); TaskPetRuntime.adapter = undefined;
      TaskPetRuntime.update(false, false, false, (error as Error).message || 'pet 小窗暂时无法开启，请重试');
    }
  }
  static async hide(): Promise<void> {
    if (TaskPetRuntime.state.busy || !TaskPetRuntime.adapter) return;
    TaskPetRuntime.update(TaskPetRuntime.state.active, TaskPetRuntime.state.visible, true);
    try { await TaskPetRuntime.adapter.stop(); TaskPetRuntime.adapter.dispose(); TaskPetRuntime.adapter = undefined; }
    catch (_) { TaskPetRuntime.update(TaskPetRuntime.state.active, TaskPetRuntime.state.visible, false, '小窗尚未关闭，请重试或使用小窗关闭按钮'); }
  }
  static async restore(taskId: string): Promise<void> {
    try { await TaskPetRuntime.adapter?.restore(taskId); }
    catch (_) { TaskPetRuntime.update(TaskPetRuntime.state.active, TaskPetRuntime.state.visible, false, '暂时无法打开任务，请从桌面返回 App'); }
  }
  static dispose(): void {
    TaskPetRuntime.generation++;
    TaskPetRuntime.adapter?.dispose(); TaskPetRuntime.adapter = undefined; TaskPetRuntime.context = undefined;
    TaskPetRuntime.update(false, false, false);
  }
}
