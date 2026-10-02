import { AppAppearance, defaultAppAppearance, scaledAppFontSize } from '../../../core/settings/AppAppearance';
import { AppAppearanceRuntime } from '../../../app/AppAppearanceRuntime';
import { PinchTouchTracker } from '../../../shared/model/PinchTracker';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';

/** A stable wrapper: changing text scale must not recreate navigation, drafts or SSH panes. */
@Component
export struct AppFontScaleSurface {
  @BuilderParam content: () => void;
  @Prop @Watch('onEnabledChanged') scalingEnabled: boolean = true;
  @StorageProp('workbenchForeground') @Watch('onForegroundChanged') private foreground: boolean = true;
  @StorageProp('appAppearance') @Watch('onAppearanceChanged') private appearance: AppAppearance = defaultAppAppearance();
  @State private pinching: boolean = false;
  @State private previewSize: number = 14;
  @State private error: string = '';
  private active: boolean = false;
  private pending: boolean = false;
  private applying: boolean = false;
  private startSize: number = 14;
  private touch: PinchTouchTracker = new PinchTouchTracker();
  private frame: FrameUpdate = new FrameUpdate();

  aboutToAppear(): void {
    this.active = true; this.previewSize = AppAppearanceRuntime.preferences().fontSize;
  }
  aboutToDisappear(): void { this.finishPinch(); this.active = false; this.frame.cancel(); }
  private onForegroundChanged(): void { if (!this.foreground) this.finishPinch(); }
  private onEnabledChanged(): void { if (!this.scalingEnabled) this.finishPinch(); }
  private onAppearanceChanged(): void {
    // A settings/Agent font change wins over a pending gesture. Our own previews keep it alive.
    if (this.applying || this.appearance.fontSize === this.previewSize) return;
    this.touch.cancel(); this.frame.cancel(); this.pinching = false; this.pending = false;
    this.previewSize = this.appearance.fontSize; this.error = '';
  }

  private handleTouch(event: TouchEvent): void {
    if (event.type === TouchType.Cancel) { this.finishPinch(); this.touch.reset(); return; }
    if (!this.active || !this.scalingEnabled || !this.foreground) { this.finishPinch(); return; }
    const update = this.touch.update(event);
    if (update.consume) event.stopPropagation();
    if (update.phase === 'start') {
      this.startSize = AppAppearanceRuntime.preferences().fontSize;
      this.previewSize = this.startSize; this.pinching = true; this.error = '';
    }
    if (update.phase === 'start' || update.phase === 'update') this.updatePinch(update.scale);
    if (update.phase === 'end') this.finishPinch();
  }
  private updatePinch(scale: number): void {
    if (!this.pinching || !Number.isFinite(scale) || scale <= 0) return;
    const size = scaledAppFontSize(this.startSize, scale);
    if (size === this.previewSize) return;
    this.previewSize = size;
    this.frame.request(this.getUIContext(), (): void => { if (this.pinching) this.applyPreview(); });
  }
  private applyPreview(): boolean {
    const current = AppAppearanceRuntime.preferences();
    if (current.fontSize === this.previewSize) return true;
    this.applying = true;
    try {
      // Always retain the latest theme/accent; the gesture only edits font size.
      AppAppearanceRuntime.preview({ theme: current.theme, accent: current.accent, fontSize: this.previewSize });
      this.pending = true; return true;
    } catch (_) { this.error = '界面字号暂时无法调整，请在外观设置中重试。'; return false; }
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
      AppAppearanceRuntime.save(AppAppearanceRuntime.preferences());
      this.pending = false; this.error = '';
    } catch (_) { this.error = '界面字号未能保存，当前预览已保留。'; }
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      this.content()
      if (this.pinching) {
        Text('界面字号 ' + this.previewSize).fontSize('13vp').fontColor($r('app.color.text_primary'))
          .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd,
            top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
          .backgroundColor($r('app.color.raised_background')).borderRadius(ComponentMetrics.controlRadius)
          .margin({ top: ComponentMetrics.spaceSm }).hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
      }
      if (this.error.length > 0) {
        Column({ space: ComponentMetrics.spaceXs }) {
          Text(this.error).fontSize(12).fontColor($r('app.color.error_color'))
          if (this.pending) {
            Button('重试保存').id('app-font-save-retry').height(ComponentMetrics.touchSize)
              .onClick(() => this.savePreview())
          }
        }.padding(ComponentMetrics.spaceMd).constraintSize({ maxWidth: '90%' })
          .backgroundColor($r('app.color.raised_background')).borderRadius(ComponentMetrics.controlRadius)
          .margin({ top: ComponentMetrics.spaceSm }).onTouch((event: TouchEvent) => event.stopPropagation())
      }
    }.width('100%').height('100%').onTouch((event: TouchEvent) => this.handleTouch(event))
  }
}
