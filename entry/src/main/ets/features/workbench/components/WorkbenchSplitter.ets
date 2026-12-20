import { localized } from '../../../shared/i18n/Localization';
import { WORKBENCH_DIVIDER_WIDTH } from '../../../app/navigation/WorkbenchLayout';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';

const HANDLE_WIDTH: number = 12;
const HANDLE_HEIGHT: number = 48;
const TOUCH_WIDTH: number = 44;
const TOUCH_HEIGHT: number = 72;

@Component
export struct WorkbenchSplitter {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop sidebar: boolean = false;
  @Prop collapseProgress: number = 0;
  @Prop resizeEnabled: boolean = true;
  onResizeEnd: (offsetX: number) => void = () => {};
  onResizeCancel: () => void = () => {};
  onResizeStart: () => void = () => {};
  onResize: (offsetX: number) => void = () => {};
  @State private paneHeight: number = 0;
  @State private dragging: boolean = false;
  @State private hovered: boolean = false;
  private resizeFrame: FrameUpdate = new FrameUpdate();

  aboutToDisappear(): void { this.cancelDrag(); }

  private startDrag(): void {
    if (!this.resizeEnabled) return;
    this.dragging = true; this.onResizeStart();
  }
  private updateDrag(offsetX: number): void {
    if (!this.dragging || !Number.isFinite(offsetX)) return;
    this.resizeFrame.request(this.getUIContext(), (): void => {
      if (this.dragging) this.onResize(offsetX);
    });
  }
  private endDrag(offsetX: number): void {
    if (!this.dragging) return;
    this.resizeFrame.cancel();
    this.dragging = false; this.onResizeEnd(offsetX);
  }
  private cancelDrag(): void {
    if (!this.dragging) return;
    this.resizeFrame.cancel();
    this.dragging = false; this.onResizeCancel();
  }

  build() {
    Stack() {
      SafeAreaPaint({ coverTop: true, paintColor: $r('app.color.workbench_divider') })
      Column() {
        if (this.collapseProgress > 0) {
          WorkbenchIcon({ name: 'chevron-right', iconSize: 12,
            color: this.collapseProgress > 0.5 ? $r('app.color.text_primary') : $r('app.color.text_muted') })
        } else {
          Column().width(this.dragging || this.hovered ? 3 : 2).height(24).borderRadius(1)
            .backgroundColor(this.dragging ? $r('app.color.text_primary') : $r('app.color.workbench_muted'))
            .opacity(this.dragging || this.hovered ? 1 : 0.45)
        }
      }
        .width(this.collapseProgress > 0 ? 18 : HANDLE_WIDTH).height(this.collapseProgress > 0.5 ? 54 : HANDLE_HEIGHT).borderRadius(HANDLE_WIDTH / 2)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(this.dragging ? $r('app.color.selected_background') :
          this.hovered ? $r('app.color.workbench_tab') : Color.Transparent)
        .animation({ duration: 120, curve: Curve.EaseOut })
        .hitTestBehavior(HitTestMode.None)
    }
      .id(this.sidebar ? 'sidebar-splitter' : 'workbench-splitter')
      .width(WORKBENCH_DIVIDER_WIDTH).height('100%').clip(false).zIndex(2)
      .accessibilityText(this.sidebar ? this.localized($r('app.string.wb_resize')) : this.collapseProgress > 0.5 ?
        this.localized($r('app.string.workspace_release_to_collapse_the_tools_pane')) :
        this.localized($r('app.string.workspace_drag_to_resize_continue_dragging_right_to_collapse')))
      .onAreaChange((_oldArea: Area, newArea: Area) => { this.paneHeight = Number(newArea.height); })
      // The line consumes one vp; only the central handle expands its touch target into the panes.
      .responseRegion({ x: (WORKBENCH_DIVIDER_WIDTH - TOUCH_WIDTH) / 2,
        y: Math.max(0, (this.paneHeight - TOUCH_HEIGHT) / 2), width: TOUCH_WIDTH, height: TOUCH_HEIGHT })
      .onHover((over: boolean) => { this.hovered = over; })
      .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
        .onActionStart(() => this.startDrag())
        .onActionUpdate((event: GestureEvent) => this.updateDrag(event.offsetX))
        .onActionEnd((event: GestureEvent) => this.endDrag(event.offsetX))
        .onActionCancel(() => this.cancelDrag()))
  }
}
