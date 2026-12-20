import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

/**
 * Chooses which device a settings page edits: "This device" first, then each SSH host. A row of
 * selectable segments sits at the top of the page content and scrolls sideways when hosts do not fit.
 * Pages own the selection, drafts and unsaved-change guards; every tap is forwarded to `onSelect`.
 */
@Component
export struct SettingsDevicePicker {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop pickerId: string = '';
  /** Segment labels; index 0 is this device unless `includesThisDevice` is false. */
  @Prop options: string[] = [];
  @Prop includesThisDevice: boolean = true;
  @Prop @Watch('revealSelection') selectedIndex: number = 0;
  @Prop available: boolean = true;
  @State private hovered: number = -1;
  onSelect: (index: number) => void = (_index: number): void => {};
  private scroller: Scroller = new Scroller();
  private segmentStarts: Map<number, number> = new Map<number, number>();
  private segmentWidths: Map<number, number> = new Map<number, number>();
  private visibleWidth: number = 0;

  private accessibleName(label: string, index: number): string {
    return this.localized($r('app.string.settings_configure_device_named'), label) + (index === this.selectedIndex ?
      this.localized($r('app.string.settings_selected_325')) : this.localized($r('app.string.settings_not_selected_326')));
  }

  /** Keeps the selected segment on screen, e.g. a restored host far down a long list. */
  private revealSelection(): void {
    const start = this.segmentStarts.get(this.selectedIndex);
    const width = this.segmentWidths.get(this.selectedIndex);
    if (start === undefined || width === undefined || !Number.isFinite(start) || this.visibleWidth <= 0) return;
    const offset = this.scroller.currentOffset().xOffset;
    if (start - M.pageInset < offset) this.scroller.scrollTo({ xOffset: Math.max(0, start - M.pageInset), yOffset: 0 });
    else if (start + width + M.pageInset > offset + this.visibleWidth)
      this.scroller.scrollTo({ xOffset: start + width + M.pageInset - this.visibleWidth, yOffset: 0 });
  }

  private measured(index: number, area: Area): void {
    this.segmentStarts.set(index, Number(area.position.x));
    this.segmentWidths.set(index, Number(area.width));
    if (index === this.selectedIndex) this.revealSelection();
  }

  @Builder private segment(label: string, index: number) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: M.spaceXs }) {
        WorkbenchIcon({ name: index === 0 && this.includesThisDevice ? 'device' : 'server', iconSize: M.iconInline,
          color: index === this.selectedIndex ? $r('app.color.text_primary') : $r('app.color.text_secondary') })
        Text(label).fontSize(M.sessionTitle).lineHeight(M.lineBody)
          .fontWeight(index === this.selectedIndex ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(index === this.selectedIndex ? $r('app.color.text_primary') : $r('app.color.text_secondary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
      }
    }.id(this.pickerId + '-' + index)
      .constraintSize({ minHeight: M.touchSize, maxWidth: M.settingsDevicePickerMaxWidth })
      .padding({ left: M.spaceMd, right: M.spaceMd, top: M.spaceXs, bottom: M.spaceXs })
      .borderRadius(M.controlRadius)
      .hoverEffect(HoverEffect.None).onHover((over: boolean): void => { this.hovered = over ? index : -1; })
      .backgroundColor(index === this.selectedIndex ? $r('app.color.settings_selected') :
        this.hovered === index ? $r('app.color.settings_hover') : Color.Transparent)
      .enabled(this.available).accessibilityText(this.accessibleName(label, index))
      .onAreaChange((_old: Area, area: Area): void => this.measured(index, area))
      .onClick((): void => this.onSelect(index))
  }

  build() {
    Scroll(this.scroller) {
      Row({ space: M.spaceXs }) {
        ForEach(this.options, (label: string, index: number) => {
          this.segment(label, index)
        }, (label: string, index: number): string => index + ':' + label)
      }.padding({ left: M.pageInset, right: M.pageInset })
    }.id(this.pickerId).width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      .align(Alignment.Start).padding({ bottom: M.spaceMd })
      .onAreaChange((_old: Area, area: Area): void => { this.visibleWidth = Number(area.width); this.revealSelection(); })
  }
}
