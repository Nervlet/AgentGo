import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { localized } from '../../../shared/i18n/Localization';
import { AgentQueuedMessage } from '../../../core/agent/AgentProtocol';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { queueCanCancel, queueCanRestore, queuePreview, queueStatusLabel, queueSummary, sessionPanelNarrow,
  sessionPanelScrollHeight, sessionPanelWidth, visibleQueue } from '../model/ConversationSessionPresentation';

@Component
export struct ConversationQueueBar {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  private statusLabel(item: AgentQueuedMessage): string { this.appLanguageRevision; return queueStatusLabel(item); }

  private summaryLabel(): string { this.appLanguageRevision; return queueSummary(this.queue); }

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
  onSteer: (requestId: string) => void = () => {};
  onRestore: (entry: AgentQueuedMessage) => void = () => {};

  private rows(): AgentQueuedMessage[] { return visibleQueue(this.queue); }
  private steerable(): AgentQueuedMessage | undefined {
    return this.rows().find((item: AgentQueuedMessage) => item.status === 'queued' && item.mode === 'followUp');
  }
  private narrow(): boolean { return sessionPanelNarrow(this.availableWidth); }
  private cancelEnabled(): boolean { return this.connected && !this.busy; }
  @Builder private queueItem(item: AgentQueuedMessage, index: number) {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        WorkbenchIcon({ name: item.mode === 'steer' ? 'return' : 'history', iconSize: 13, color: this.accent })
        Text(String(index + 1) + '. ' + this.statusLabel(item)).fontSize(ComponentMetrics.typeCaption).fontColor(this.accent).layoutWeight(1)
      }.width('100%')
      Row({ space: 4 }) {
        Text(item.prompt).fontSize(13).lineHeight(20).maxLines(6).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor($r('app.color.text_primary')).layoutWeight(1).copyOption(CopyOptions.InApp)
        if (item.status === 'queued') {
          Button({ type: ButtonType.Normal, stateEffect: false }) {
            WorkbenchIcon({ name: 'close', iconSize: 17 })
          }.id('queue-cancel-' + item.requestId).width(44).height(44).padding(0).backgroundColor(Color.Transparent)
            .borderRadius(10).enabled(this.cancelEnabled()).opacity(this.cancelEnabled() ? 1 : 0.4)
            .accessibilityText(this.localized($r('app.string.chat_cancel_queue_item'), index + 1))
            .onClick(() => this.onCancel(item.requestId))
        }
      }.width('100%').alignItems(VerticalAlign.Top)
      if (item.status === 'unknown') {
        Text($r('app.string.chat_after_reconnecting_confirm_whether_the_message_was_received_befor')).fontSize(ComponentMetrics.typeCaption).lineHeight(17)
          .fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (item.status === 'interrupted') {
        Text($r('app.string.chat_some_actions_may_have_run_check_the_results_before_sending_again')).fontSize(ComponentMetrics.typeCaption).lineHeight(17)
          .fontColor($r('app.color.text_secondary')).width('100%')
      }
      if (item.error) {
        Text(item.error).fontSize(ComponentMetrics.typeCaption).lineHeight(17).fontColor($r('app.color.error_color')).width('100%')
      }
      if ((queueCanCancel(item) && item.status === 'unknown') || queueCanRestore(item)) {
        Row() {
          Blank()
          if (item.status === 'unknown') {
            Button(this.localized($r('app.string.chat_confirm_cancellation')), { type: ButtonType.Normal, stateEffect: false }).height(44).padding({ left: 10, right: 10 })
              .fontSize(12).backgroundColor(Color.Transparent).fontColor(this.accent).borderRadius(8)
              .enabled(this.cancelEnabled()).opacity(this.cancelEnabled() ? 1 : 0.4)
              .onClick(() => this.onCancel(item.requestId))
          }
          if (queueCanRestore(item)) {
            Button(item.status === 'interrupted' ? this.localized($r('app.string.chat_copy_to_composer')) : this.localized($r('app.string.chat_move_to_composer')), { type: ButtonType.Normal, stateEffect: false })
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
        Text($r('app.string.chat_queued_messages')).fontSize(16).fontWeight(FontWeight.Medium).layoutWeight(1).fontColor($r('app.color.text_primary'))
        if (this.rows().length > 0) {
          Text(String(this.rows().length)).fontSize(12).fontColor($r('app.color.text_secondary')).margin({ right: 4 })
        }
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          WorkbenchIcon({ name: 'close', iconSize: 18 })
        }.width(44).height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(10)
          .accessibilityText(this.localized($r('app.string.chat_close_queued_messages'))).onClick(() => this.opened = false)
      }.width('100%').margin({ top: this.narrow() ? 0 : 4 })
      Text($r('app.string.chat_steering_messages_run_after_this_response_queued_messages_wait_un'))
        .fontSize(ComponentMetrics.typeCaption).lineHeight(17).fontColor($r('app.color.text_muted')).width('100%').margin({ bottom: 3 })
      Scroll(this.queueScroller) {
        Column() {
          if (this.rows().length === 0) {
            Text($r('app.string.chat_no_queued_messages')).fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')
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
        Row({ space: 0 }) {
          Button({ type: ButtonType.Normal, stateEffect: false }) {
            Row({ space: 7 }) {
              WorkbenchIcon({ name: 'history', iconSize: 15, color: this.accent })
              Text(this.summaryLabel()).fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.accent).maxLines(1)
              Text(queuePreview(this.queue)).fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              WorkbenchIcon({ name: 'chevron-right', iconSize: 14, color: this.accent })
            }.width('100%')
          }.id('conversation-queue').layoutWeight(1).height(44).padding({ left: 10, right: 8 })
            .backgroundColor(Color.Transparent)
            .accessibilityText(this.localized($r('app.string.chat_queue_accessibility'), this.summaryLabel(), queuePreview(this.queue)))
            .onClick(() => this.opened = true)
          if (this.steerable()) {
            Button({ type: ButtonType.Normal, stateEffect: false }) {
              Text(this.localized($r('app.string.chat_steer'))).fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.accent)
            }.id('conversation-queue-steer').height(44).padding({ left: 8, right: 10 })
              .backgroundColor(Color.Transparent).enabled(this.connected).borderRadius(8)
              .accessibilityText(this.localized($r('app.string.chat_steer')))
              .onClick(() => { const item = this.steerable(); if (item) this.onSteer(item.requestId); })
          }
        }.width('100%').height(44).backgroundColor(this.accentBackground)
          .borderRadius({ topLeft: 11, topRight: 11, bottomLeft: 4, bottomRight: 4 })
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
