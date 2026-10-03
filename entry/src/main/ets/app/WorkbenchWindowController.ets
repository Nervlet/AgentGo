import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

/** Owns system chrome without changing the user's workbench layout preference. */
class WindowFocusBinding {
  private mainWindow: window.Window;
  private requested: boolean = false;
  private active: boolean = true;
  private released: boolean = false;
  private revision: number = 0;
  private completedRevision: number = -1;
  private running: boolean = false;
  private initialLayoutFullscreen: boolean = false;
  private avoidAreaListener = (event: window.AvoidAreaOptions): void => {
    if (event.type === window.AvoidAreaType.TYPE_CUTOUT) this.publishCutout(event.area);
    else if (event.type === window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR) this.publishNavigation(event.area);
    else if (event.type === window.AvoidAreaType.TYPE_KEYBOARD) this.publishKeyboard(event.area);
  };

  constructor(mainWindow: window.Window) {
    this.mainWindow = mainWindow;
    try {
      this.initialLayoutFullscreen = mainWindow.getWindowProperties().isLayoutFullScreen;
      mainWindow.on('avoidAreaChange', this.avoidAreaListener);
      this.refreshSafeAreas();
    } catch {
      hilog.warn(0x0000, 'NervletSSH', 'Cannot read the initial window safe area');
    }
  }

  update(fullscreen: boolean, active: boolean, force: boolean = false): void {
    if (this.released || (!force && this.requested === fullscreen && this.active === active)) return;
    this.requested = fullscreen;
    this.active = active;
    this.revision += 1;
    this.reconcile();
  }

  release(): void {
    if (this.released) return;
    this.released = true;
    this.revision += 1;
    try { this.mainWindow.off('avoidAreaChange', this.avoidAreaListener); } catch { }
    this.reconcile();
  }

  refreshSafeAreas(): void {
    try { this.publishCutout(this.mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT)); } catch { }
    try { this.publishNavigation(this.mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR)); } catch { }
    try { this.publishKeyboard(this.mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_KEYBOARD)); } catch { }
  }

  private publishNavigation(area: window.AvoidArea): void {
    if (this.released) return;
    try {
      AppStorage.setOrCreate('workbenchNavigationBottom', this.mainWindow.getUIContext().px2vp(Math.max(0, area.bottomRect.height)));
    } catch { }
  }

  private publishKeyboard(area: window.AvoidArea): void {
    if (this.released) return;
    AppStorage.setOrCreate('workbenchKeyboardVisible', area.bottomRect.height > 0);
  }

  private publishCutout(area: window.AvoidArea): void {
    if (this.released) return;
    try {
      const ui = this.mainWindow.getUIContext();
      // Tool content and its controls share these physical display exclusions.
      AppStorage.setOrCreate('workbenchCutoutTop', ui.px2vp(Math.max(0, area.topRect.top + area.topRect.height)));
      AppStorage.setOrCreate('workbenchCutoutRight', ui.px2vp(Math.max(0, area.rightRect.width)));
      AppStorage.setOrCreate('workbenchCutoutBottom', ui.px2vp(Math.max(0, area.bottomRect.height)));
      AppStorage.setOrCreate('workbenchCutoutLeft', ui.px2vp(Math.max(0, area.leftRect.width)));
    } catch { }
  }

  private async reconcile(): Promise<void> {
    if (this.running) return;
    this.running = true;
    try {
      while (this.completedRevision !== this.revision) {
        const revision = this.revision;
        const fullscreen = this.requested && this.active && !this.released;
        try {
          await this.mainWindow.setWindowLayoutFullScreen(fullscreen || this.initialLayoutFullscreen);
        } catch {
          hilog.warn(0x0000, 'NervletSSH', 'Cannot update the immersive window layout');
        }
        // Do not hide bars for an entry request that was cancelled while the OS was resizing.
        if (revision !== this.revision) continue;
        try {
          await this.mainWindow.setWindowSystemBarEnable(fullscreen ? [] : ['status', 'navigation']);
        } catch {
          hilog.warn(0x0000, 'NervletSSH', 'Cannot update system bar visibility');
        }
        this.completedRevision = revision;
        this.refreshSafeAreas();
      }
    } finally {
      this.running = false;
    }
  }
}

export class WorkbenchWindowController {
  private static binding?: WindowFocusBinding;
  private static fullscreen: boolean = false;
  private static active: boolean = true;

  static attach(mainWindow: window.Window): void {
    WorkbenchWindowController.binding?.release();
    AppStorage.setOrCreate('workbenchCutoutTop', 0);
    AppStorage.setOrCreate('workbenchCutoutRight', 0);
    AppStorage.setOrCreate('workbenchCutoutBottom', 0);
    AppStorage.setOrCreate('workbenchCutoutLeft', 0);
    AppStorage.setOrCreate('workbenchNavigationBottom', 0);
    AppStorage.setOrCreate('workbenchKeyboardVisible', false);
    const binding = new WindowFocusBinding(mainWindow);
    WorkbenchWindowController.binding = binding;
    binding.update(WorkbenchWindowController.fullscreen, WorkbenchWindowController.active, true);
  }

  static setFullscreen(fullscreen: boolean): void {
    WorkbenchWindowController.fullscreen = fullscreen;
    WorkbenchWindowController.binding?.update(fullscreen, WorkbenchWindowController.active);
  }

  static refreshSafeAreas(): void { WorkbenchWindowController.binding?.refreshSafeAreas(); }

  static foreground(active: boolean): void {
    WorkbenchWindowController.active = active;
    WorkbenchWindowController.binding?.update(WorkbenchWindowController.fullscreen, active, true);
  }

  static detach(): void {
    WorkbenchWindowController.binding?.release();
    WorkbenchWindowController.binding = undefined;
    WorkbenchWindowController.fullscreen = false;
    AppStorage.setOrCreate('workbenchCutoutTop', 0);
    AppStorage.setOrCreate('workbenchCutoutRight', 0);
    AppStorage.setOrCreate('workbenchCutoutBottom', 0);
    AppStorage.setOrCreate('workbenchCutoutLeft', 0);
    AppStorage.setOrCreate('workbenchNavigationBottom', 0);
    AppStorage.setOrCreate('workbenchKeyboardVisible', false);
  }
}
