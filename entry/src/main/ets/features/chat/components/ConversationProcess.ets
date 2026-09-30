import { AgentDetail } from '../../../core/agent/AgentProtocol';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { ConversationProcessData, processViewportHeight } from '../model/ConversationProcessData';
import { ChatMessageState, ChatContentBlockState } from '../model/MarkdownPresentation';
import { toolDisplayName, toolInputPreview } from '../model/ConversationPresentation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ConversationContentBlock } from './ConversationContentBlock';
import { ConversationChangedFiles } from './ConversationChangedFiles';

@Component
export struct ConversationProcess {
  @ObjectLink @Watch('processChanged') message: ChatMessageState;
  @Prop detailsInline: boolean = true;
  onToggle: () => void = (): void => {};
  onOpenFile: (path: string) => void = () => {};
  onReadDetail: (ref: string, field: string, offset: number) => Promise<AgentDetail> = async () => { throw new Error('请先连接会话'); };
  onBeforeResize: () => void = (): void => {};

  onContentChanged: () => void = (): void => {};
  private processData: ConversationProcessData = new ConversationProcessData();
  private processScroller: Scroller = new Scroller();
  private following: boolean = true;
  private touching: boolean = false;
  private processOffset: number = 0;
  private followTimer: number = -1;
  private active: boolean = false;
  aboutToAppear(): void { this.active = true; this.processChanged(); }
  aboutToDisappear(): void {
    this.active = false;
    if (this.followTimer !== -1) clearTimeout(this.followTimer);
    this.followTimer = -1;
  }
  private processChanged(): void {
    this.processData.update(this.message.items);
    this.scheduleFollow();
  }
  private scheduleFollow(): void {
    if (!this.active || this.followTimer !== -1 || !this.following || this.touching || !this.message.running || !this.message.expanded) return;
    this.followTimer = setTimeout((): void => {
      this.followTimer = -1;
      if (this.active && this.following && !this.touching && this.message.running && this.message.expanded) {
        try { this.processScroller.scrollEdge(Edge.Bottom); } catch (_) {}
      }
    }, 30);
  }
  private userWillScroll(source: ScrollSource): void {
    if (source !== ScrollSource.SCROLLER && source !== ScrollSource.SCROLLER_ANIMATION && source !== ScrollSource.EDGE_EFFECT) this.following = false;
  }
  private scrollStopped(): void {
    try { this.following = this.processScroller.isAtEnd(); } catch (_) {}
  }
  private restoreScroll(): void {
    if (!this.following) {
      try { this.processScroller.scrollTo({ xOffset: 0, yOffset: this.processOffset }); } catch (_) {}
    }
    this.scheduleFollow();
  }
  private beforeDetailResize(): void { this.following = false; this.onBeforeResize(); }

  private activity(): string {
    const latest = this.message.items[this.message.items.length - 1];
    if (!latest) return '';
    if (latest.type === 'toolCall') return toolDisplayName(latest.toolName) + ' ' + toolInputPreview(latest.input);
    if (latest.type === 'thinking') return '正在思考…';
    return latest.text.replace(/\s+/g, ' ').slice(0, 140);
  }

  build() {
    Column({ space: 0 }) {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Row({ space: 6 }) {
          Row() {
            if (this.message.running) LoadingProgress().width(14).height(14)
            else WorkbenchIcon({ name: 'history', iconSize: 14, color: $r('app.color.text_secondary') })
          }.width(24).height(24).justifyContent(FlexAlign.Center).flexShrink(0)
            .borderRadius(12).backgroundColor($r('app.color.component_chip'))
          Text(this.message.summary).fontSize(13).fontColor($r('app.color.text_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          WorkbenchIcon({ name: this.message.expanded ? 'chevron-down' : 'chevron-right', iconSize: 14 })
        }.width('100%').height(34).padding({ left: 5, right: 9 }).borderRadius(17)
          .backgroundColor($r('app.color.component_surface'))
          .border({ width: 0.5, color: $r('app.color.component_border') })
      }.id('conversation-process-' + this.message.id).height(44).width('100%').padding(0)
        .backgroundColor(Color.Transparent).accessibilityText(this.message.summary + '，' + (this.message.expanded ? '收起' : '展开'))
        .onClick(() => this.onToggle())
      if (this.message.running && !this.message.expanded) {
        Text(this.activity()).fontSize(12).fontColor($r('app.color.text_muted')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').padding({ left: 22, right: 8, bottom: 6 })
      }
      if (this.message.expanded && this.message.running) {
        List({ space: 8, scroller: this.processScroller }) {
          LazyForEach(this.processData, (item: ChatContentBlockState) => {
            ListItem() {
              ConversationContentBlock({ block: item, onReadDetail: this.onReadDetail, compactPreview: true,
                onBeforeResize: () => this.beforeDetailResize(), onContentChanged: () => this.onContentChanged() })
            }.width('100%')
          }, (item: ChatContentBlockState) => item.id)
        }.id('conversation-process-list-' + this.message.id).width('100%')
          .height(processViewportHeight(this.message.items.length)).cachedCount(1)
          .maintainVisibleContentPosition(true).scrollBar(BarState.Auto).edgeEffect(EdgeEffect.None)
          .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
          .onAppear(() => this.restoreScroll()).onSizeChange(() => this.scheduleFollow())
          .onWillScroll((_offset: number, _state: ScrollState, source: ScrollSource) => this.userWillScroll(source))
          .onDidScroll(() => { try { this.processOffset = this.processScroller.currentOffset().yOffset; } catch (_) {} })
          .onScrollStop(() => this.scrollStopped())
          .onTouch((event: TouchEvent) => { this.touching = event.type === TouchType.Down || event.type === TouchType.Move; })
          .padding({ left: 6, right: 6 }).margin({ bottom: 6 })
      } else if (this.message.expanded && this.detailsInline) {
        Column({ space: 8 }) {
          ForEach(this.message.items, (item: ChatContentBlockState) => {
            ConversationContentBlock({ block: item, onReadDetail: this.onReadDetail, onBeforeResize: () => this.onBeforeResize() })
          }, (item: ChatContentBlockState) => item.id)
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 14, right: 2, bottom: 8 })
          .border({ width: { left: 1 }, color: $r('app.color.divider_color') })
      }
      if (!this.message.running && !this.message.expanded && this.message.changedFiles.length > 0) {
        ConversationChangedFiles({ files: this.message.changedFiles,
          onOpen: (path: string) => this.onOpenFile(path), onShowAll: () => this.onToggle() })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).borderRadius(ComponentMetrics.surfaceRadius)
  }
}
