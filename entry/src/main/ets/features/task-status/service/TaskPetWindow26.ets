import floatView from '@ohos.window.floatView';
import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { TaskPetWindow } from '../../../core/application/TaskPetWindow';

/** Only loaded after the API-version and capability guards in TaskPetRuntime. */
export class TaskPetWindow26 implements TaskPetWindow {
  private controller?: floatView.FloatViewController;
  private active: boolean = false;
  private onState: (active: boolean, visible: boolean) => void = () => {};
  private resolveStart?: () => void;
  private rejectStart?: (error: Error) => void;
  private resolveStop?: () => void;
  private rejectStop?: (error: Error) => void;
  private startTimer: number = -1;
  private stopTimer: number = -1;
  private requestedSize(limits: floatView.FloatViewLimits): window.Size {
    let width = Math.max(limits.minSize.width, Math.min(limits.maxSize.width, vp2px(280)));
    let height = Math.max(limits.minSize.height, Math.min(limits.maxSize.height, vp2px(230)));
    const ratio = width / height;
    if (limits.ratioLimits.length > 0 && !limits.ratioLimits.some(limit => ratio >= limit.minRatio && ratio <= limit.maxRatio)) {
      const limit = limits.ratioLimits[0], adjusted = Math.max(limit.minRatio, Math.min(limit.maxRatio, ratio));
      height = Math.max(limits.minSize.height, Math.min(limits.maxSize.height, width / adjusted));
      width = Math.max(limits.minSize.width, Math.min(limits.maxSize.width, height * adjusted));
    }
    return { width: Math.round(width), height: Math.round(height) };
  }
  private updateAvoidArea(): void {
    const properties = this.controller?.getWindowProperties();
    if (properties) AppStorage.setOrCreate('taskPetTopInset', px2vp(properties.avoidArea.topRect.height));
  }
  async start(context: common.UIAbilityContext, onState: (active: boolean, visible: boolean) => void): Promise<void> {
    if (!floatView.isFloatViewEnabled()) throw new Error('当前设备尚未开放 pet 小窗，仍可使用桌面卡片');
    this.onState = onState;
    const template = floatView.FloatViewTemplateType.ROUNDED_RECTANGLE;
    const controller = await floatView.create({ context, templateType: template }); this.controller = controller;
    controller.onStateChange((info: floatView.FloatViewStateChangeInfo): void => {
      if (info.state === floatView.FloatViewState.STARTED) {
        this.active = true; this.updateAvoidArea(); this.onState(true, true);
        if (this.startTimer !== -1) clearTimeout(this.startTimer); this.startTimer = -1;
        this.resolveStart?.(); this.resolveStart = undefined; this.rejectStart = undefined;
      } else if (info.state === floatView.FloatViewState.STOPPED || info.state === floatView.FloatViewState.ERROR) {
        this.active = false; this.onState(false, false);
        if (this.startTimer !== -1) clearTimeout(this.startTimer); this.startTimer = -1;
        if (this.stopTimer !== -1) clearTimeout(this.stopTimer); this.stopTimer = -1;
        this.rejectStart?.(new Error('pet 小窗未能启动，请重试')); this.rejectStart = undefined; this.resolveStart = undefined;
        this.resolveStop?.(); this.resolveStop = undefined; this.rejectStop = undefined;
      } else { this.onState(this.active, false); }
    });
    controller.onLimitsChange((limits: floatView.FloatViewLimits): void => {
      controller.setWindowSize(this.requestedSize(limits)).then(() => this.updateAvoidArea()).catch(() => {});
    });
    controller.onRectChange((): void => this.updateAvoidArea());
    await controller.setUIContext('pages/TaskPet');
    await controller.setWindowSize(this.requestedSize(floatView.getFloatViewLimits(template)));
    // The request promise is not proof of success; wait for the native STARTED event.
    try {
      await new Promise<void>((resolve, reject) => {
        this.resolveStart = resolve; this.rejectStart = reject;
        this.startTimer = setTimeout((): void => { this.startTimer = -1; reject(new Error('等待小窗启动超时，请重试')); }, 8000);
        controller.start().catch((error: Error): void => reject(error));
      });
    }
    catch (error) { if (this.startTimer !== -1) clearTimeout(this.startTimer); this.startTimer = -1; this.dispose(); throw error as Error; }
  }
  async stop(): Promise<void> {
    if (!this.controller || !this.active) { this.onState(false, false); return; }
    await new Promise<void>((resolve, reject) => {
      this.resolveStop = resolve; this.rejectStop = reject;
      this.stopTimer = setTimeout((): void => { this.stopTimer = -1; reject(new Error('等待小窗关闭超时')); }, 5000);
      this.controller?.stop().catch((error: Error): void => {
        if (this.stopTimer !== -1) clearTimeout(this.stopTimer); this.stopTimer = -1;
        this.resolveStop = undefined; this.rejectStop = undefined; reject(error);
      });
    });
  }
  async restore(taskId: string): Promise<void> {
    if (!this.controller || !this.active) throw new Error('小窗已关闭');
    await this.controller.restoreMainWindow({ taskSurfaceTaskId: taskId });
  }
  dispose(): void {
    if (this.startTimer !== -1) clearTimeout(this.startTimer);
    if (this.stopTimer !== -1) clearTimeout(this.stopTimer);
    this.startTimer = -1; this.stopTimer = -1;
    this.rejectStart?.(new Error('小窗已关闭')); this.rejectStart = undefined; this.resolveStart = undefined;
    this.rejectStop?.(new Error('小窗已关闭')); this.rejectStop = undefined; this.resolveStop = undefined;
    const controller = this.controller; this.controller = undefined;
    if (controller) {
      if (this.active) controller.stop().catch(() => {});
      controller.offLimitsChange(); controller.offRectChange(); controller.offStateChange();
    }
    this.active = false;
  }
}
