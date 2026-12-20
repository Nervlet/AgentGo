import { window } from '@kit.ArkUI';
import { deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { WindowChrome, desktopWindowChrome, emptyWindowChrome } from '../shared/model/WindowChrome';
import { ComponentMetrics } from '../shared/model/ComponentMetrics';

/** Owns system chrome without changing the user's workbench layout preference. */
class WindowFocusBinding {
  private mainWindow: window.Window;
  private requested: boolean = false;
  private compactHeader: boolean = false;
  private active: boolean = true;
  private released: boolean = false;
  private revision: number = 0;
  private completedRevision: number = -1;
  private running: boolean = false;
  private initialLayoutFullscreen: boolean = false;
  private desktopReady: boolean = false;
  private initialDecorVisible: boolean = true;
  private initialDecorHeight: number = 37;
  private decorHeight: number = 37;
  private publishedChrome: string = '';
  private titleButtonsListener = (_rect: window.TitleButtonRect): void => this.publishChrome();
  private windowSizeListener = (_size: window.Size): void => this.publishChrome();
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

  update(fullscreen: boolean, active: boolean, compactHeader: boolean, force: boolean = false): void {
    if (this.released) return;
    if (this.compactHeader !== compactHeader) {
      this.compactHeader = compactHeader;
      this.publishChrome();
    }
    if (!force && this.requested === fullscreen && this.active === active) return;
    this.requested = fullscreen;
    this.active = active;
    this.revision += 1;
    this.reconcile();
  }

  release(): void {
    if (this.released) return;
    this.released = true;
    this.revision += 1;
    this.restoreDesktopChrome();
    try { this.mainWindow.off('avoidAreaChange', this.avoidAreaListener); } catch { }
    this.reconcile();
  }

  refreshSafeAreas(): void {
    try { this.publishCutout(this.mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT)); } catch { }
    try { this.publishNavigation(this.mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR)); } catch { }
    try { this.publishKeyboard(this.mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_KEYBOARD)); } catch { }
    this.publishChrome();
  }

  /** Window-decoration APIs must run after loadContent, and never run on phones or foldables. */
  contentReady(): void {
    if (this.released || this.desktopReady || !desktopWindowChrome(deviceInfo.deviceType)) return;
    try {
      this.initialDecorVisible = this.mainWindow.getWindowDecorVisible();
      this.initialDecorHeight = this.mainWindow.getWindowDecorHeight();
      this.decorHeight = this.initialDecorHeight;
      this.mainWindow.setWindowDecorVisible(false);
      this.desktopReady = true;
      this.mainWindow.on('windowTitleButtonRectChange', this.titleButtonsListener);
      this.mainWindow.on('windowSizeChange', this.windowSizeListener);
      this.publishChrome();
    } catch {
      this.restoreDesktopChrome();
      hilog.warn(0x0000, 'NervletSSH', 'Cannot integrate the desktop title bar');
    }
  }

  private publishChrome(): void {
    if (!this.desktopReady || this.released) return;
    try {
      const properties = this.mainWindow.getWindowProperties();
      const ui = this.mainWindow.getUIContext();
      // Native decoration and ArkUI both follow the window's custom density.
      const height = this.compactHeader ? ComponentMetrics.touchSize : ComponentMetrics.desktopHeaderHeight;
      if (height !== this.decorHeight) {
        this.decorHeight = height;
        this.mainWindow.setWindowDecorHeight(height);
      }
      const rect = this.mainWindow.getTitleButtonRect();
      const chrome: WindowChrome = { enabled: true, windowWidth: ui.px2vp(properties.windowRect.width),
        right: rect.right, top: rect.top, width: rect.width, height: rect.height };
      const serialized = JSON.stringify(chrome);
      if (serialized !== this.publishedChrome) {
        this.publishedChrome = serialized;
        AppStorage.setOrCreate('workbenchWindowChrome', chrome);
      }
    } catch {
      // Keep the original system bar if control positions cannot be obtained reliably.
      this.restoreDesktopChrome();
    }
  }

  private restoreDesktopChrome(): void {
    if (!this.desktopReady) return;
    this.desktopReady = false;
    try { this.mainWindow.off('windowTitleButtonRectChange', this.titleButtonsListener); } catch { }
    try { this.mainWindow.off('windowSizeChange', this.windowSizeListener); } catch { }
    try { this.mainWindow.setWindowDecorHeight(this.initialDecorHeight); } catch { }
    try { this.mainWindow.setWindowDecorVisible(this.initialDecorVisible); } catch { }
    this.publishedChrome = '';
    AppStorage.setOrCreate('workbenchWindowChrome', emptyWindowChrome());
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
  private static compactHeader: boolean = false;
  private static active: boolean = true;

  static attach(mainWindow: window.Window): void {
    WorkbenchWindowController.binding?.release();
    AppStorage.setOrCreate('workbenchCutoutTop', 0);
    AppStorage.setOrCreate('workbenchCutoutRight', 0);
    AppStorage.setOrCreate('workbenchCutoutBottom', 0);
    AppStorage.setOrCreate('workbenchCutoutLeft', 0);
    AppStorage.setOrCreate('workbenchNavigationBottom', 0);
    AppStorage.setOrCreate('workbenchKeyboardVisible', false);
    AppStorage.setOrCreate('workbenchWindowChrome', emptyWindowChrome());
    const binding = new WindowFocusBinding(mainWindow);
    WorkbenchWindowController.binding = binding;
    binding.update(WorkbenchWindowController.fullscreen, WorkbenchWindowController.active, WorkbenchWindowController.compactHeader, true);
  }

  static setFullscreen(fullscreen: boolean, compactHeader: boolean = false): void {
    WorkbenchWindowController.fullscreen = fullscreen;
    WorkbenchWindowController.compactHeader = fullscreen && compactHeader;
    WorkbenchWindowController.binding?.update(fullscreen, WorkbenchWindowController.active, WorkbenchWindowController.compactHeader);
  }

  static refreshSafeAreas(): void { WorkbenchWindowController.binding?.refreshSafeAreas(); }
  static contentReady(): void { WorkbenchWindowController.binding?.contentReady(); }

  static foreground(active: boolean): void {
    WorkbenchWindowController.active = active;
    WorkbenchWindowController.binding?.update(WorkbenchWindowController.fullscreen, active, WorkbenchWindowController.compactHeader, true);
  }

  static detach(): void {
    WorkbenchWindowController.binding?.release();
    WorkbenchWindowController.binding = undefined;
    WorkbenchWindowController.fullscreen = false;
    WorkbenchWindowController.compactHeader = false;
    AppStorage.setOrCreate('workbenchCutoutTop', 0);
    AppStorage.setOrCreate('workbenchCutoutRight', 0);
    AppStorage.setOrCreate('workbenchCutoutBottom', 0);
    AppStorage.setOrCreate('workbenchCutoutLeft', 0);
    AppStorage.setOrCreate('workbenchNavigationBottom', 0);
    AppStorage.setOrCreate('workbenchKeyboardVisible', false);
    AppStorage.setOrCreate('workbenchWindowChrome', emptyWindowChrome());
  }
}
