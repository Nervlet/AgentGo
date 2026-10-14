import { localized } from '../shared/i18n/Localization';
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
        if (!validAppZoom(percent)) throw new Error(localized($r('app.string.app_invalid_interface_zoom_3')));
        AppZoomRuntime.current = percent; AppZoomRuntime.saved = percent;
      }
    } catch (_) { AppStorage.setOrCreate('appZoomError', localized($r('app.string.app_could_not_read_interface_zoom_using_100_4'))); }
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
        AppStorage.setOrCreate('appZoomError', localized($r('app.string.app_the_previous_zoom_is_not_supported_on_this_display_5')));
      }
      AppStorage.setOrCreate('appZoomAvailable', true);
    } catch (_) {
      AppStorage.setOrCreate('appZoomError', localized($r('app.string.app_interface_zoom_is_unavailable_reopen_the_app_and_try_6')));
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
    } catch (_) { AppStorage.setOrCreate('appZoomError', localized($r('app.string.app_could_not_read_display_size_try_again_later_7'))); }
  }
  private static refreshDensity(density: number): void {
    if (!AppZoomRuntime.stage || density === AppZoomRuntime.systemDensity || !Number.isFinite(density) || density <= 0) return;
    AppZoomRuntime.systemDensity = density;
    try { AppZoomRuntime.apply(AppZoomRuntime.current); }
    catch (_) {
      try { AppZoomRuntime.apply(100); } catch (_) {}
      AppStorage.setOrCreate('appZoomError', localized($r('app.string.app_the_previous_zoom_is_not_supported_on_this_display_5')));
    }
  }
  private static apply(percent: number): void {
    if (!AppZoomRuntime.stage) throw new Error(localized($r('app.string.app_interface_zoom_is_not_ready_8')));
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
    if (!AppZoomRuntime.path) throw new Error(localized($r('app.string.app_interface_zoom_is_not_ready_8')));
    AppZoomRuntime.preview(percent);
    if (percent === AppZoomRuntime.saved) return;
    writeSettingsFile(AppZoomRuntime.path, JSON.stringify(percent));
    AppZoomRuntime.saved = percent;
  }
  static commitPreview(): void { AppZoomRuntime.save(AppZoomRuntime.current); }
}
