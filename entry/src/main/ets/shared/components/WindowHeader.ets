import { WindowChrome, emptyWindowChrome, windowHeaderInset } from '../model/WindowChrome';
import { ComponentMetrics } from '../model/ComponentMetrics';

/** Reserve native controls on desktops while painting separators across the complete header. */
@Component
export struct WindowHeader {
  @StorageProp('workbenchWindowChrome') @Watch('refreshInset') private chrome: WindowChrome = emptyWindowChrome();
  @BuilderParam content: () => void;
  @Prop desktopHeight: number = ComponentMetrics.desktopHeaderHeight;
  @Prop contentAlign: FlexAlign = FlexAlign.Start;
  // Floating action bars must not consume hits in the empty space above a sibling toolbar.
  @Prop hitTestMode: HitTestMode = HitTestMode.Default;
  @Prop separatorWidth: number = 0;
  @Prop separatorColor: ResourceColor = $r('app.color.divider_color');
  @Prop fillColor: ResourceColor = Color.Transparent;
  @State private inset: number = 0;
  @State private minimumHeight: number = 0;
  private x: number = 0;
  private y: number = 0;
  private measuredWidth: number = 0;
  private measuredHeight: number = 0;

  private refreshInset(): void {
    this.inset = windowHeaderInset(this.chrome, this.x, this.y, this.measuredWidth, this.measuredHeight, ComponentMetrics.spaceSm);
  }
  private measure(area: Area): void {
    this.x = Number(area.globalPosition.x);
    this.y = Number(area.globalPosition.y);
    this.minimumHeight = Math.abs(this.y) < 1 ? this.desktopHeight : 0;
    this.measuredWidth = Number(area.width);
    this.measuredHeight = Number(area.height);
    this.refreshInset();
  }
  build() {
    if (this.chrome.enabled) {
      Row() { this.content() }.width('100%').padding({ right: this.inset })
        .hitTestBehavior(this.hitTestMode)
        .constraintSize({ minHeight: this.minimumHeight })
        .justifyContent(this.contentAlign)
        .backgroundColor(this.fillColor)
        .border({ width: { bottom: this.separatorWidth }, color: this.separatorColor })
        .onAreaChange((_previous: Area, current: Area): void => this.measure(current))
    } else if (this.separatorWidth > 0) {
      Row() { this.content() }.width('100%').backgroundColor(this.fillColor)
        .hitTestBehavior(this.hitTestMode)
        .border({ width: { bottom: this.separatorWidth }, color: this.separatorColor })
    } else {
      this.content()
    }
  }
}
