import { ConversationAnchor, navigationIndexAt, navigationTicks } from '../model/ConversationNavigation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

/** A touch-sized target with a visually quiet rail; previews never move the conversation. */
@Component
export struct ConversationNavigator {
  @Prop anchors: ConversationAnchor[] = [];
  @Prop activeIndex: number = 0;
  @Prop availableWidth: number = 320;
  @Prop unseen: boolean = false;
  @Prop @Watch('cancelPreview') contextKey: string = '';
  onBegin: () => void = (): void => {};
  onCancel: () => void = (): void => {};
  onJump: (id: string) => void = (_id: string): void => {};
  onLatest: () => void = (): void => {};
  @State private trackHeight: number = 0;
  @State private previewId: string = '';
  @State private previewIndex: number = -1;
  @State private previewY: number = 0;
  @State private previewHeight: number = 150;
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

  private ticks(): number[] {
    return navigationTicks(this.anchors.length, Math.floor(this.trackHeight / 7), this.selectedIndex());
  }

  private tickY(index: number): number {
    return 6 + index / Math.max(1, this.anchors.length - 1) * Math.max(0, this.trackHeight - 12);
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
      Row() {
        Text((this.selectedIndex() + 1) + ' / ' + this.anchors.length).fontSize(11)
          .fontColor($r('app.color.text_muted')).layoutWeight(1)
        Text(this.previewAnchor()?.time ?? '').fontSize(11).fontColor($r('app.color.text_muted')).maxLines(1)
      }.width('100%')
      Text(this.previewAnchor()?.label ?? '').fontSize(13).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.previewAnchor()?.preview ?? '').fontSize(12).lineHeight(18)
        .fontColor($r('app.color.text_secondary')).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text('松手跳转').fontSize(10).fontColor($r('app.color.text_muted'))
    }.id('conversation-nav-preview').width(this.previewWidth())
      .constraintSize({ maxHeight: Math.min(170, this.trackHeight) }).padding(10)
      .alignItems(HorizontalAlign.Start).borderRadius(12)
      .backgroundColor($r('app.color.raised_background'))
      .border({ width: 1, color: $r('app.color.divider_color') })
      .shadow({ radius: 10, color: '#22000000', offsetY: 3 })
      .position({ x: this.previewLeft(), y: this.previewTop() }).clip(true).hitTestBehavior(HitTestMode.None)
      .onAreaChange((_old: Area, area: Area) => { this.previewHeight = Number(area.height); })
  }

  build() {
    Column({ space: 0 }) {
      Button({ type: ButtonType.Normal }) {
        WorkbenchIcon({ name: 'chevron-up', iconSize: 14, color: $r('app.color.text_muted') })
      }.id('conversation-nav-first').width(44).height(44).padding(0).borderRadius(8)
        .backgroundColor(Color.Transparent).accessibilityText('跳到对话开头')
        .onClick(() => { this.cancelPreview(); if (this.anchors.length > 0) this.onJump(this.anchors[0].id); })
      Stack({ alignContent: Alignment.TopStart }) {
        ForEach(this.ticks(), (index: number) => {
          Rect().width(index === this.selectedIndex() ? 22 : (index % 5 === 0 ? 14 : 8)).height(2).radius(1)
            .fill(index === this.selectedIndex() ? $r('app.color.text_primary') : $r('app.color.text_muted'))
            .opacity(index === this.selectedIndex() ? 0.9 : 0.35)
            .position({ x: index === this.selectedIndex() ? 11 : (index % 5 === 0 ? 19 : 25), y: this.tickY(index) }).hitTestBehavior(HitTestMode.None)
        }, (index: number) => index.toString())
        if (this.previewId.length > 0) this.preview()
      }.id('conversation-nav-track').width(44).layoutWeight(1).clip(false)
        .backgroundColor(Color.Transparent)
        .onAreaChange((_old: Area, area: Area) => {
          const height = Number(area.height);
          if (height !== this.trackHeight) this.cancelPreview();
          this.trackHeight = height;
        })
        .onTouch((event: TouchEvent) => this.touch(event))
        .accessibilityText('对话定位，第 ' + (this.selectedIndex() + 1) + ' 段，共 ' + this.anchors.length + ' 段')
        .accessibilityDescription('上下拖动预览对话，松手跳转')
      Button({ type: ButtonType.Normal }) {
        Stack({ alignContent: Alignment.TopEnd }) {
          WorkbenchIcon({ name: 'chevron-down', iconSize: 15,
            color: this.unseen ? $r('app.color.text_primary') : $r('app.color.text_muted') })
          if (this.unseen) Circle().width(4).height(4).fill($r('app.color.text_primary')).position({ x: 16, y: -3 })
        }
      }.id('conversation-nav-latest').width(44).height(44).padding(0).borderRadius(8)
        .backgroundColor(Color.Transparent).accessibilityText(this.unseen ? '有新回复，回到最新' : '回到最新')
        .onClick(() => { this.cancelPreview(); this.onLatest(); })
    }.id('conversation-navigator').width(44).height('100%').clip(false)
  }
}
