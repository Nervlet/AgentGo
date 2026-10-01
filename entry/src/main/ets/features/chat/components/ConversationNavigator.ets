import { ConversationAnchor, navigationIndexAt, navigationTicks, navigationTickRange } from '../model/ConversationNavigation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';

/** A touch-sized target with a visually quiet rail; previews never move the conversation. */
@Component
export struct ConversationNavigator {
  @Prop anchors: ConversationAnchor[] = [];
  @Prop activeIndex: number = 0;
  @Prop visibleEndIndex: number = -1;
  @Prop availableWidth: number = 320;
  @Prop unseen: boolean = false;
  @Prop complete: boolean = true;
  @Prop loading: boolean = false;
  @Prop busy: boolean = false;
  @Prop @Watch('cancelPreview') contextKey: string = '';
  onBegin: () => void = (): void => {};
  onCancel: () => void = (): void => {};
  onJump: (id: string) => void = (_id: string): void => {};
  onLatest: () => void = (): void => {};
  @State private trackHeight: number = 0;
  @State private previewId: string = '';
  @State private previewIndex: number = -1;
  @State private previewY: number = 0;
  @State private previewHeight: number = 104;
  private fingerId: number = -1;

  aboutToDisappear(): void { this.cancelPreview(); }

  private cancelPreview(): void {
    const wasPreviewing = this.fingerId >= 0;
    this.fingerId = -1; this.previewId = ''; this.previewIndex = -1;
    if (wasPreviewing) this.onCancel();
  }

  private selectedIndex(): number {
    return Math.max(0, Math.min(this.anchors.length - 1, this.previewIndex >= 0 ? this.previewIndex : this.activeIndex));
  }

  private tickCount(): number {
    return Math.min(this.anchors.length, Math.max(3, Math.min(80, Math.floor(Math.max(0, this.trackHeight - 12) / 8) + 1)));
  }

  private ticks(): number[] {
    return navigationTicks(this.anchors.length, this.tickCount());
  }

  private tickSlotY(slot: number): number {
    return 6 + slot / Math.max(1, this.tickCount() - 1) * Math.max(0, this.trackHeight - 12);
  }

  private visibleTick(slot: number): boolean {
    const range = navigationTickRange(this.anchors.length, this.tickCount(), this.activeIndex, this.visibleEndIndex);
    return range.start >= 0 && slot >= range.start && slot <= range.end;
  }

  private previewTick(slot: number): boolean {
    if (this.previewIndex < 0) return false;
    const range = navigationTickRange(this.anchors.length, this.tickCount(), this.previewIndex, this.previewIndex);
    return slot === range.start;
  }

  private previewDistance(slot: number): number {
    const range = navigationTickRange(this.anchors.length, this.tickCount(), this.previewIndex, this.previewIndex);
    return range.start < 0 ? -1 : Math.abs(slot - range.start);
  }

  private tickWidth(slot: number): number {
    if (this.previewIndex < 0) return slot % 5 === 0 ? 12 : 8;
    const distance = this.previewDistance(slot);
    return distance === 0 ? 28 : distance === 1 ? 20 : distance === 2 ? 14 : distance === 3 ? 10 : 8;
  }

  private tickOpacity(slot: number): number {
    if (this.previewIndex < 0) return this.visibleTick(slot) ? 0.85 : 0.24;
    if (this.previewTick(slot)) return 0.95;
    const distance = this.previewDistance(slot);
    return distance === 1 ? 0.5 : distance === 2 ? 0.38 : distance === 3 ? 0.28 : 0.18;
  }

  private positionDescription(): string {
    const range = this.visibleEndIndex >= this.activeIndex ? '，当前可见第 ' + (this.activeIndex + 1) + ' 至 ' + (this.visibleEndIndex + 1) + ' 段' : '';
    return (this.complete ? '对话定位' : '已加载范围定位') + range + '，共 ' + this.anchors.length + ' 段' +
      (this.previewIndex >= 0 ? '，正在预览第 ' + (this.previewIndex + 1) + ' 段' : '');
  }

  private jumpToFirst(): void {
    this.cancelPreview();
    if (!this.busy && !this.loading && this.anchors.length > 0) this.onJump(this.anchors[0].id);
  }

  private previewAnchor(): ConversationAnchor | undefined {
    return this.anchors[this.previewIndex];
  }

  private previewTop(): number {
    return Math.max(0, Math.min(this.trackHeight - this.previewHeight, this.previewY - 56));
  }

  private previewWidth(): number {
    return Math.min(284, Math.max(0, this.availableWidth - 56));
  }

  private previewLeft(): number {
    // Open into the conversation, leaving a gap beside the right-hand touch rail.
    return -this.previewWidth() - 4;
  }

  private touch(event: TouchEvent): void {
    event.stopPropagation();
    if (event.type === TouchType.Cancel) { this.cancelPreview(); return; }
    if (this.busy) { this.cancelPreview(); return; }
    if (event.type === TouchType.Down) {
      if (this.fingerId >= 0 || event.changedTouches.length === 0) return;
      this.fingerId = event.changedTouches[0].id;
      this.onBegin();
    }
    if (this.fingerId < 0) return;
    const point = event.changedTouches.find((touch: TouchObject) => touch.id === this.fingerId);
    if (!point) return;
    this.previewY = Math.max(6, Math.min(this.trackHeight - 6, point.y));
    const index = navigationIndexAt(this.previewY - 6, this.trackHeight - 12, this.anchors.length);
    if (index >= 0) { this.previewIndex = index; this.previewId = this.anchors[index].id; }
    if (event.type === TouchType.Up) {
      const id = this.previewId;
      this.fingerId = -1; this.previewId = ''; this.previewIndex = -1;
      if (id) this.onJump(id);
      else this.onCancel();
    }
  }

  @Builder private preview() {
    Column({ space: 6 }) {
      Row({ space: ComponentMetrics.spaceSm }) {
        Text((this.complete ? '第 ' : '已加载 ') + (this.selectedIndex() + 1) + ' / ' + this.anchors.length + ' 段').fontSize(ComponentMetrics.typeCaption)
          .fontColor($r('app.color.text_muted')).layoutWeight(1).maxLines(2)
        Text(this.previewAnchor()?.time ?? '').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).maxLines(1)
      }.width('100%')
      Text(this.previewAnchor()?.label ?? '').fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text('松手跳转').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
    }.id('conversation-nav-preview').width(this.previewWidth())
      .constraintSize({ maxHeight: this.trackHeight }).padding(ComponentMetrics.spaceMd)
      .alignItems(HorizontalAlign.Start).borderRadius(12)
      .backgroundColor($r('app.color.raised_background'))
      .border({ width: 1, color: $r('app.color.divider_color') })
      .shadow({ radius: 10, color: '#22000000', offsetY: 3 })
      .position({ x: this.previewLeft(), y: this.previewTop() }).clip(true).hitTestBehavior(HitTestMode.None)
      .onAreaChange((_old: Area, area: Area) => { this.previewHeight = Number(area.height); })
  }

  @Builder private navigationMenu() {
    Menu() {
      MenuItem({ content: this.complete ? '跳到对话开头' : '跳到已加载范围开头' })
        .enabled(!this.busy && !this.loading && this.anchors.length > 0).onClick(() => this.jumpToFirst())
      MenuItem({ content: '回到最新' }).enabled(!this.busy)
        .onClick(() => { this.cancelPreview(); this.onLatest(); })
    }
  }

  build() {
    Column({ space: 0 }) {
      Stack({ alignContent: Alignment.TopStart }) {
        ForEach(this.ticks(), (slot: number) => {
          Row() {
            Rect().id('conversation-nav-tick-' + slot).width(this.tickWidth(slot)).height(2).radius(1)
              .fill(this.previewIndex >= 0 || this.visibleTick(slot) ? $r('app.color.text_primary') : $r('app.color.text_muted'))
              .opacity(this.tickOpacity(slot)).animation({ duration: 100, curve: Curve.EaseOut })
              .hitTestBehavior(HitTestMode.None)
          }.width(33).height(2).justifyContent(FlexAlign.End)
            .position({ x: 0, y: this.tickSlotY(slot) }).hitTestBehavior(HitTestMode.None)
        }, (index: number) => index.toString())
        if (this.previewId.length > 0) this.preview()
      }.id('conversation-nav-track').width(ComponentMetrics.touchSize).layoutWeight(1).clip(false)
        .backgroundColor(Color.Transparent)
        .onAreaChange((_old: Area, area: Area) => {
          const height = Number(area.height);
          if (height !== this.trackHeight) this.cancelPreview();
          this.trackHeight = height;
        })
        .onTouch((event: TouchEvent) => this.touch(event))
        .accessibilityText(this.positionDescription())
        .accessibilityDescription('上下拖动预览对话，松手跳转')
      Button({ type: ButtonType.Normal }) {
        Stack({ alignContent: Alignment.TopEnd }) {
          WorkbenchIcon({ name: 'chevron-down', iconSize: 15,
            color: this.unseen ? $r('app.color.text_primary') : $r('app.color.text_muted') })
          if (this.unseen) Circle().width(4).height(4).fill($r('app.color.text_primary')).position({ x: 16, y: -3 })
        }
      }.id('conversation-nav-latest').width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).padding(0).borderRadius(ComponentMetrics.controlRadius)
        .backgroundColor(this.unseen ? $r('app.color.raised_background') : Color.Transparent).enabled(!this.busy)
        .accessibilityText(this.unseen ? '有新回复，回到最新' : '回到最新')
        .accessibilityDescription('长按打开会话定位菜单')
        .onClick(() => { this.cancelPreview(); this.onLatest(); })
        .bindContextMenu(this.navigationMenu, ResponseType.LongPress)
    }.id('conversation-navigator').width(ComponentMetrics.touchSize).height('100%').padding({ top: ComponentMetrics.spaceSm }).clip(false)
  }
}
