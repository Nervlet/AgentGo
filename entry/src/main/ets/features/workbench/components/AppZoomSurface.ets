import { AppKeyboardFocus } from '../../../shared/model/AppKeyboard';
import { localized } from '../../../shared/i18n/Localization';
import { APP_ZOOM_STEP, MAX_APP_ZOOM, MIN_APP_ZOOM, scaledAppZoom } from '../../../core/settings/AppZoom';
import { KeyCode } from '@kit.InputKit';
import { AppZoomRuntime } from '../../../app/AppZoomRuntime';
import { PinchTouchTracker } from '../../../shared/model/PinchTracker';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { FormAction } from '../../../shared/components/FormAction';

/** A stable wrapper: changing window scale must not recreate navigation, drafts or SSH panes. */
@Component
export struct AppZoomSurface {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @BuilderParam content: () => void;
  onViewportChanged: (width: number, height: number) => void = (_width: number, _height: number): void => {};
  @Prop @Watch('onEnabledChanged') scalingEnabled: boolean = true;
  @StorageProp('imagePreviewActive') @Watch('onEnabledChanged') private imagePreviewActive: boolean = false;
  @StorageProp('workbenchForeground') @Watch('onForegroundChanged') private foreground: boolean = true;
  @StorageProp('appZoomPercent') @Watch('onZoomChanged') private zoomPercent: number = 100;
  @StorageProp('appZoomAvailable') private available: boolean = false;
  @State private pinching: boolean = false;
  @State private previewPercent: number = 100;
  @State private error: string = '';
  private active: boolean = false;
  private pending: boolean = false;
  private applying: boolean = false;
  private startPercent: number = 100;
  private gestureDensity: number = 1;
  private touch: PinchTouchTracker = new PinchTouchTracker();
  private frame: FrameUpdate = new FrameUpdate();
  private viewportFrame: FrameUpdate = new FrameUpdate(true);
  private densityListener = (): void => { this.scheduleViewportRead(); };

  aboutToAppear(): void {
    this.active = true; this.previewPercent = AppZoomRuntime.percent();
    this.getUIContext().getUIObserver().on('densityUpdate', this.densityListener);
    this.scheduleViewportRead();
  }
  aboutToDisappear(): void {
    this.finishPinch(); this.active = false; this.frame.cancel(); this.viewportFrame.cancel();
    this.getUIContext().getUIObserver().off('densityUpdate', this.densityListener);
  }
  private scheduleViewportRead(): void {
    if (!this.active) return;
    this.viewportFrame.request(this.getUIContext(), (): void => {
      if (!this.active) return;
      const ui = this.getUIContext();
      // Density can change while the physical root rect stays identical: onAreaChange alone misses it.
      // Read the laid-out content rect, not the display/window rect, so keyboard and safe areas stay excluded.
      const size = ui.getComponentUtils().getRectangleById('app-zoom-surface').size;
      const width = ui.px2vp(size.width);
      const height = ui.px2vp(size.height);
      if (Number.isFinite(width) && width > 0 && Number.isFinite(height) && height > 0) {
        this.onViewportChanged(width, height);
      }
    });
  }
  private onForegroundChanged(): void { if (!this.foreground) this.finishPinch(); }
  private onEnabledChanged(): void { if (!this.scalingEnabled || this.imagePreviewActive) this.finishPinch(); }
  private onZoomChanged(): void {
    // An external zoom change wins over a pending gesture. Our own previews keep it alive.
    if (this.applying || this.zoomPercent === this.previewPercent) return;
    this.touch.cancel(); this.frame.cancel(); this.pinching = false; this.pending = false;
    this.previewPercent = this.zoomPercent; this.error = '';
  }

  private zoomKeyAction(event: KeyEvent): string {
    if (!event.getModifierKeyState?.(['Ctrl']) || event.getModifierKeyState?.(['Alt']) || event.metaKey) return '';
    if (event.keyCode === KeyCode.KEYCODE_EQUALS || event.keyCode === KeyCode.KEYCODE_PLUS ||
      event.keyCode === KeyCode.KEYCODE_NUMPAD_ADD) return 'in';
    // Ctrl+Shift+- is Ctrl+_ in terminals; leave that chord and shifted digits to the focused view.
    if (event.getModifierKeyState?.(['Shift'])) return '';
    if (event.keyCode === KeyCode.KEYCODE_MINUS || event.keyCode === KeyCode.KEYCODE_NUMPAD_SUBTRACT) return 'out';
    return event.keyCode === KeyCode.KEYCODE_0 || event.keyCode === KeyCode.KEYCODE_NUMPAD_0 ? 'reset' : '';
  }

  private handleKey(event: KeyEvent): boolean {
    if (!this.active || !this.scalingEnabled || this.imagePreviewActive || !this.foreground) return false;
    if (!this.available && AppKeyboardFocus.scope() !== 'terminal') return false;
    const action = this.zoomKeyAction(event);
    if (!action) return false;
    if (event.type === KeyType.Down) this.zoomFromKeyboard(action);
    return true;
  }

  private zoomFromKeyboard(action: string): void {
    if (!this.active || !this.scalingEnabled || this.imagePreviewActive || !this.foreground) return;
    if (AppKeyboardFocus.zoomTerminal(action) || !this.available) return;
    this.finishPinch();
    const current = AppZoomRuntime.percent();
    this.previewPercent = action === 'reset' ? 100 :
      Math.max(MIN_APP_ZOOM, Math.min(MAX_APP_ZOOM, current + (action === 'in' ? APP_ZOOM_STEP : -APP_ZOOM_STEP)));
    if (this.applyPreview()) this.savePreview();
  }

  private handleTouch(event: TouchEvent): void {
    if (event.type === TouchType.Cancel) { this.finishPinch(); this.touch.reset(); return; }
    if (!this.active || !this.scalingEnabled || this.imagePreviewActive || !this.foreground || !this.available) { this.finishPinch(); return; }
    if (event.type === TouchType.Down && event.touches.every((point: TouchObject): boolean =>
      event.changedTouches.some((changed: TouchObject): boolean => changed.id === point.id))) {
      this.gestureDensity = this.getUIContext().vp2px(1);
    }
    // Keep finger distances in the initial coordinate system while window vp units change.
    const update = this.touch.update(event, this.getUIContext().vp2px(1) / this.gestureDensity);
    if (update.consume) event.stopPropagation();
    if (update.phase === 'start') {
      this.startPercent = AppZoomRuntime.percent();
      this.previewPercent = this.startPercent; this.pinching = true; this.error = '';
    }
    if (update.phase === 'start' || update.phase === 'update') this.updatePinch(update.scale);
    if (update.phase === 'end') this.finishPinch();
  }
  private updatePinch(scale: number): void {
    if (!this.pinching || !Number.isFinite(scale) || scale <= 0) return;
    const size = scaledAppZoom(this.startPercent, scale);
    if (size === this.previewPercent) return;
    this.previewPercent = size;
    this.frame.request(this.getUIContext(), (): void => { if (this.pinching) this.applyPreview(); });
  }
  private applyPreview(): boolean {
    if (AppZoomRuntime.percent() === this.previewPercent) return true;
    this.applying = true;
    try {
      AppZoomRuntime.preview(this.previewPercent);
      this.pending = true; return true;
    } catch (_) { this.error = this.localized($r('app.string.workspace_interface_scaling_is_temporarily_unavailable_try_again_in')); return false; }
    finally { this.applying = false; }
  }
  private finishPinch(): void {
    this.touch.cancel(); this.frame.cancel();
    if (!this.pinching) return;
    this.pinching = false;
    if (this.applyPreview()) this.savePreview();
  }
  private savePreview(): void {
    if (!this.pending) return;
    try {
      AppZoomRuntime.commitPreview();
      this.pending = false; this.error = '';
    } catch (_) { this.error = this.localized($r('app.string.workspace_could_not_save_interface_scaling_your_preview_is')); }
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      this.content()
      if (this.pinching) {
        Text(this.localized($r('app.string.workspace_interface_scale_percent'), this.previewPercent)).fontSize('13vp').fontColor($r('app.color.text_primary'))
          .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd,
            top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
          .backgroundColor($r('app.color.raised_background')).borderRadius(ComponentMetrics.controlRadius)
          .margin({ top: ComponentMetrics.spaceSm }).hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
      }
      if (this.error.length > 0) {
        Column({ space: ComponentMetrics.spaceSm }) {
          Text(this.error).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.error_color'))
          if (this.pending) {
            FormAction({ actionId: 'app-zoom-save-retry', label: this.localized($r('app.string.workspace_retry_save')), primary: true,
              onAction: (): void => this.savePreview() })
          }
        }.padding(ComponentMetrics.spaceMd).constraintSize({ maxWidth: '90%' })
          .backgroundColor($r('app.color.raised_background')).borderRadius(ComponentMetrics.controlRadius)
          .margin({ top: ComponentMetrics.spaceSm }).onTouch((event: TouchEvent) => event.stopPropagation())
      }
    }.id('app-zoom-surface').width('100%').height('100%')
      // Page shortcuts also work before any child owns keyboard focus. Pre-IME handling retains numpad support.
      .keyboardShortcut('=', [ModifierKey.CTRL], (): void => this.zoomFromKeyboard('in'))
      .keyboardShortcut('=', [ModifierKey.CTRL, ModifierKey.SHIFT], (): void => this.zoomFromKeyboard('in'))
      .keyboardShortcut('+', [ModifierKey.CTRL], (): void => this.zoomFromKeyboard('in'))
      .keyboardShortcut('+', [ModifierKey.CTRL, ModifierKey.SHIFT], (): void => this.zoomFromKeyboard('in'))
      .keyboardShortcut('-', [ModifierKey.CTRL], (): void => this.zoomFromKeyboard('out'))
      .keyboardShortcut('0', [ModifierKey.CTRL], (): void => this.zoomFromKeyboard('reset'))
      .onKeyPreIme((event: KeyEvent): boolean => this.handleKey(event))
      .onAreaChange((): void => this.scheduleViewportRead())
      .onTouch((event: TouchEvent) => this.handleTouch(event))
  }
}
