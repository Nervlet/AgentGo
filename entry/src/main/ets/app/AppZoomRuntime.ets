import { common } from '@kit.AbilityKit';
import { display, window } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { readSettingsFile, writeSettingsFile } from '../core/storage/SettingsFile';
import { appZoomDensity, validAppZoom } from '../core/settings/AppZoom';

/** Window density remeasures the existing tree, including vp controls and responsive breakpoints. */
export class AppZoomRuntime {
  private static path: string = '';
  private static stage?: window.WindowStage;
  private static mainWindow?: window.Window;
  private static current: number = 100;
  private static saved: number = 100;
  private static systemDensity: number = 1;
  private static densityListener = (density: number): void => { AppZoomRuntime.refreshDensity(density); };
  private static displayListener = (_id: number): void => { AppZoomRuntime.refreshDisplay(); };

  static configure(context: common.UIAbilityContext): void {
    AppZoomRuntime.path = context.filesDir + '/app-zoom-v1.json';
    AppZoomRuntime.current = 100; AppZoomRuntime.saved = 100;
    try {
      const text = readSettingsFile(AppZoomRuntime.path, 256);
      if (text !== undefined) {
        const percent = JSON.parse(text) as number;
        if (!validAppZoom(percent)) throw new Error('缩放配置无效');
        AppZoomRuntime.current = percent; AppZoomRuntime.saved = percent;
      }
    } catch (_) { AppStorage.setOrCreate('appZoomError', '界面缩放配置暂时无法读取，已使用 100%'); }
    AppStorage.setOrCreate('appZoomPercent', AppZoomRuntime.current);
    AppStorage.setOrCreate('appZoomAvailable', false);
  }

  /** Called after loadContent; no window/content recreation is needed for subsequent previews. */
  static attach(stage: window.WindowStage): void {
    AppZoomRuntime.detach();
    if (deviceInfo.sdkApiVersion < 15) return;
    try {
      AppZoomRuntime.stage = stage;
      const mainWindow = stage.getMainWindowSync();
      AppZoomRuntime.mainWindow = mainWindow;
      AppZoomRuntime.systemDensity = display.getDisplayByIdSync(mainWindow.getWindowProperties().displayId).densityPixels;
      mainWindow.on('systemDensityChange', AppZoomRuntime.densityListener);
      display.on('change', AppZoomRuntime.displayListener);
      try { AppZoomRuntime.apply(AppZoomRuntime.current); }
      catch (_) {
        AppZoomRuntime.apply(100);
        AppStorage.setOrCreate('appZoomError', '当前屏幕不支持原缩放比例，已恢复 100%');
      }
      AppStorage.setOrCreate('appZoomAvailable', true);
    } catch (_) {
      AppStorage.setOrCreate('appZoomError', '界面缩放暂时不可用，请重新打开应用后重试');
      AppZoomRuntime.detach();
    }
  }

  static detach(): void {
    try { AppZoomRuntime.mainWindow?.off('systemDensityChange', AppZoomRuntime.densityListener); } catch (_) {}
    try { display.off('change', AppZoomRuntime.displayListener); } catch (_) {}
    AppZoomRuntime.stage = undefined; AppZoomRuntime.mainWindow = undefined;
    AppStorage.setOrCreate('appZoomAvailable', false);
  }

  static percent(): number { return AppZoomRuntime.current; }
  static refreshDisplay(): void {
    if (!AppZoomRuntime.mainWindow) return;
    try {
      AppZoomRuntime.refreshDensity(display.getDisplayByIdSync(AppZoomRuntime.mainWindow.getWindowProperties().displayId).densityPixels);
    } catch (_) { AppStorage.setOrCreate('appZoomError', '显示大小暂时无法读取，请稍后重试'); }
  }
  private static refreshDensity(density: number): void {
    if (!AppZoomRuntime.stage || density === AppZoomRuntime.systemDensity || !Number.isFinite(density) || density <= 0) return;
    AppZoomRuntime.systemDensity = density;
    try { AppZoomRuntime.apply(AppZoomRuntime.current); }
    catch (_) {
      try { AppZoomRuntime.apply(100); } catch (_) {}
      AppStorage.setOrCreate('appZoomError', '当前屏幕不支持原缩放比例，已恢复 100%');
    }
  }
  private static apply(percent: number): void {
    if (!AppZoomRuntime.stage) throw new Error('界面缩放尚未就绪');
    const density = appZoomDensity(AppZoomRuntime.systemDensity, percent);
    // 100% follows the system again; never multiply by an already customized window density.
    const customDensity = percent === 100 ? -1 : density;
    if (deviceInfo.sdkApiVersion >= 20) AppZoomRuntime.stage.setCustomDensity(customDensity, true);
    else AppZoomRuntime.stage.setCustomDensity(customDensity);
    AppZoomRuntime.current = percent;
    AppStorage.setOrCreate('appZoomPercent', percent);
    AppStorage.setOrCreate('appZoomError', '');
  }
  static preview(percent: number): void {
    if (percent !== AppZoomRuntime.current) AppZoomRuntime.apply(percent);
  }
  static save(percent: number): void {
    if (!AppZoomRuntime.path) throw new Error('界面缩放尚未就绪');
    AppZoomRuntime.preview(percent);
    if (percent === AppZoomRuntime.saved) return;
    writeSettingsFile(AppZoomRuntime.path, JSON.stringify(percent));
    AppZoomRuntime.saved = percent;
  }
  static commitPreview(): void { AppZoomRuntime.save(AppZoomRuntime.current); }
}
