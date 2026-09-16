import { AgentQueuedMessage } from '../../../core/agent/AgentProtocol';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { queueCanCancel, queueCanRestore, queuePreview, queueStatusLabel, queueSummary, sessionPanelNarrow,
  sessionPanelScrollHeight, sessionPanelWidth, visibleQueue } from '../model/ConversationSessionPresentation';

@Component
export struct ConversationQueueBar {
  @Prop taskId: string = '';
  @Prop queue: AgentQueuedMessage[] = [];
  @Prop connected: boolean = false;
  @Prop busy: boolean = false;
  @Prop availableWidth: number = 340;
  @Prop availableHeight: number = 600;
  @StorageProp('appAccentColor') private accent: string = '#4B78E6';
  @StorageProp('appAccentBackground') private accentBackground: string = '#EAF0FF';
  @State private opened: boolean = false;
  private queueScroller: Scroller = new Scroller();
  onCancel: (requestId: string) => void = () => {};
  onRestore: (entry: AgentQueuedMessage) => void = () => {};

  private rows(): AgentQueuedMessage[] { return visibleQueue(this.queue); }
  private narrow(): boolean { return sessionPanelNarrow(this.availableWidth); }
  private cancelEnabled(): boolean { return this.connected && !this.busy; }
  @Builder private queueItem(item: AgentQueuedMessage, index: number) {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        WorkbenchIcon({ name: item.mode === 'steer' ? 'return' : 'history', iconSize: 13, color: this.accent })
        Text(String(index + 1) + '. ' + queueStatusLabel(item)).fontSize(11).fontColor(this.accent).layoutWeight(1)
      }.width('100%')
      Row({ space: 4 }) {
        Text(item.prompt).fontSize(13).lineHeight(20).maxLines(6).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor($r('app.color.text_primary')).layoutWeight(1).copyOption(CopyOptions.InApp)
        if (item.status === 'queued') {
          Button({ type: ButtonType.Normal, stateEffect: false }) {
            WorkbenchIcon({ name: 'close', iconSize: 17 })
          }.id('queue-cancel-' + item.requestId).width(44).height(44).padding(0).backgroundColor(Color.Transparent)
            .borderRadius(10).enabled(this.cancelEnabled()).opacity(this.cancelEnabled() ? 1 : 0.4)
            .accessibilityText('取消第 ' + String(index + 1) + ' 条待发消息')
            .onClick(() => this.onCancel(item.requestId))
        }
      }.width('100%').alignItems(VerticalAlign.Top)
      if (item.status === 'unknown') {
        Text('连接恢复后先确认是否已接收，避免重复发送。').fontSize(11).lineHeight(17)
          .fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (item.status === 'interrupted') {
        Text('可能已执行部分操作，请核对结果后再发送。').fontSize(11).lineHeight(17)
          .fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (item.error) {
        Text(item.error).fontSize(11).lineHeight(17).fontColor($r('app.color.error_color')).width('100%')
      }
      if ((queueCanCancel(item) && item.status === 'unknown') || queueCanRestore(item)) {
        Row() {
          Blank()
          if (item.status === 'unknown') {
            Button('确认并取消', { type: ButtonType.Normal, stateEffect: false }).height(44).padding({ left: 10, right: 10 })
              .fontSize(12).backgroundColor(Color.Transparent).fontColor(this.accent).borderRadius(8)
              .enabled(this.cancelEnabled()).opacity(this.cancelEnabled() ? 1 : 0.4)
              .onClick(() => this.onCancel(item.requestId))
          }
          if (queueCanRestore(item)) {
            Button(item.status === 'interrupted' ? '复制到输入框' : '放回输入框', { type: ButtonType.Normal, stateEffect: false })
              .height(44).padding({ left: 10, right: 10 }).fontSize(12).backgroundColor(Color.Transparent)
              .fontColor(this.accent).borderRadius(8)
              .onClick(() => { this.onRestore(item); this.opened = false; })
          }
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 13, bottom: 12 })
  }
  @Builder private details() {
    Column() {
      if (this.narrow()) {
        Row().width(30).height(3).borderRadius(2).backgroundColor($r('app.color.divider_color')).margin({ top: 9, bottom: 2 })
      }
      Row() {
        Text('待发消息').fontSize(16).fontWeight(FontWeight.Medium).layoutWeight(1).fontColor($r('app.color.text_primary'))
        if (this.rows().length > 0) {
          Text(String(this.rows().length)).fontSize(12).fontColor($r('app.color.text_secondary')).margin({ right: 4 })
        }
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          WorkbenchIcon({ name: 'close', iconSize: 18 })
        }.width(44).height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(10)
          .accessibilityText('关闭待发消息').onClick(() => this.opened = false)
      }.width('100%').margin({ top: this.narrow() ? 0 : 4 })
      Text('补充指导在本轮响应后处理，稍后执行等待当前任务完成。')
        .fontSize(11).lineHeight(17).fontColor($r('app.color.text_muted')).width('100%').margin({ bottom: 3 })
      Scroll(this.queueScroller) {
        Column() {
          if (this.rows().length === 0) {
            Text('没有待发消息').fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
              .padding({ top: 26, bottom: 26 }).textAlign(TextAlign.Center)
          }
          ForEach(this.rows(), (item: AgentQueuedMessage, index: number) => {
            this.queueItem(item, index)
            if (index < this.rows().length - 1) Divider().color($r('app.color.divider_color'))
          }, (item: AgentQueuedMessage) => item.requestId + ':' + item.status + ':' + (item.error ?? ''))
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').constraintSize({ maxHeight: sessionPanelScrollHeight(this.availableHeight, 180) }).scrollBar(BarState.Auto)
    }.width('100%').padding({ left: 20, right: 16, bottom: 16 }).backgroundColor($r('app.color.panel_background'))
  }
  build() {
    Column() {
      if (this.rows().length > 0) {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row({ space: 7 }) {
            WorkbenchIcon({ name: 'history', iconSize: 15, color: this.accent })
            Text(queueSummary(this.queue)).fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.accent).maxLines(1)
            Text(queuePreview(this.queue)).fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            WorkbenchIcon({ name: 'chevron-right', iconSize: 14, color: this.accent })
          }.width('100%')
        }.id('conversation-queue').width('100%').height(44).padding({ left: 10, right: 10 })
          .backgroundColor(this.accentBackground).borderRadius({ topLeft: 11, topRight: 11, bottomLeft: 4, bottomRight: 4 })
          .accessibilityText(queueSummary(this.queue) + '，' + queuePreview(this.queue) + '，查看待发消息')
          .onClick(() => this.opened = true)
      }
    }.width('100%')
      .bindSheet(this.opened, this.details, {
        preferType: this.narrow() ? SheetType.BOTTOM : SheetType.POPUP,
        width: sessionPanelWidth(this.availableWidth), height: SheetSize.FIT_CONTENT,
        showClose: false, dragBar: false, backgroundColor: $r('app.color.panel_background'),
        enableOutsideInteractive: false, maskColor: '#30000000',
        onWillDismiss: (action: DismissSheetAction) => { this.opened = false; action.dismiss(); }
      })
  }
}
