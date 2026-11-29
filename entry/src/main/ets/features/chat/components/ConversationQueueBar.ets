import { localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { localized } from '../../../shared/i18n/Localization';
import { AgentQueuedMessage } from '../../../core/agent/AgentProtocol';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { FormAction } from '../../../shared/components/FormAction';
import { IconButton } from '../../../shared/components/IconButton';
import { StatusChip } from '../../../shared/components/StatusChip';
import { queueCanCancel, queueCanDismiss, queueCanRestore, queuePreview, queueStatusLabel, queueSummary, sessionPanelNarrow,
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
  @Prop @Watch('queueChanged') queue: AgentQueuedMessage[] = [];
  @Prop connected: boolean = false;
  @Prop dismissSupported: boolean = false;
  @Prop steerSupported: boolean = false;
  @Prop busy: boolean = false;
  @Prop availableWidth: number = 340;
  @Prop availableHeight: number = 600;
  @StorageProp('appAccentColor') private accent: string = '#4B78E6';
  @StorageProp('appAccentBackground') private accentBackground: string = '#EAF0FF';
  @State private opened: boolean = false;
  @State private dismissingId: string = '';
  @State private dismissErrorId: string = '';
  @State private steeringId: string = '';
  @State private steerErrorId: string = '';
  private focusAfterClose: boolean = false;
  private queueScroller: Scroller = new Scroller();
  onCancel: (requestId: string) => void = () => {};
  onDismiss: (requestId: string) => Promise<void> = async () => {};
  onSteer: (requestId: string) => Promise<void> = async () => {};
  onRestore: (entry: AgentQueuedMessage) => void = () => {};
  onFocusComposer: () => void = () => {};

  private rows(): AgentQueuedMessage[] { return visibleQueue(this.queue); }
  private steerable(): AgentQueuedMessage | undefined {
    const item = this.rows()[0];
    return this.steerSupported && item?.status === 'queued' && item.mode === 'followUp' ? item : undefined;
  }
  private narrow(): boolean { return sessionPanelNarrow(this.availableWidth); }
  private cancelEnabled(): boolean { return this.connected && !this.busy && !this.dismissingId && !this.steeringId; }
  private queueChanged(): void {
    if (this.rows().length === 0) this.opened = false;
    if (!this.rows().some((item: AgentQueuedMessage) => item.requestId === this.dismissErrorId)) this.dismissErrorId = '';
    if (this.steerable()?.requestId !== this.steerErrorId) this.steerErrorId = '';
  }
  private async steerEntry(): Promise<void> {
    const item = this.steerable();
    if (!item || !this.cancelEnabled()) return;
    this.steeringId = item.requestId; this.steerErrorId = '';
    try { await this.onSteer(item.requestId); }
    catch (_) { if (this.steerable()?.requestId === item.requestId) this.steerErrorId = item.requestId; }
    finally { this.steeringId = ''; }
  }
  private async dismissEntry(requestId: string): Promise<void> {
    if (!this.dismissSupported || !this.cancelEnabled()) return;
    this.dismissingId = requestId; this.dismissErrorId = '';
    try { await this.onDismiss(requestId); }
    catch (_) { this.dismissErrorId = requestId; }
    finally { this.dismissingId = ''; }
  }
  private editEntry(item: AgentQueuedMessage): void {
    this.onRestore(item);
    this.focusAfterClose = true;
    this.opened = false;
  }
  private sheetClosed(): void {
    if (this.focusAfterClose) { this.focusAfterClose = false; this.onFocusComposer(); }
  }

  @Builder private queueItem(item: AgentQueuedMessage, index: number) {
    Column({ space: ComponentMetrics.spaceSm }) {
      Text(item.prompt).id('queue-message-' + item.requestId)
        .fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody)
        .fontColor($r('app.color.text_primary')).width('100%').copyOption(CopyOptions.LocalDevice)
        .attributeModifier(localSelectionCopy)
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Center }) {
        StatusChip({ label: this.statusLabel(item), tone: item.status === 'failed' ? 'error' : 'neutral' })
        Row({ space: ComponentMetrics.spaceLg }) {
          if (queueCanCancel(item)) {
            FormAction({ actionId: 'queue-cancel-' + item.requestId,
              label: this.localized($r('app.string.chat_queue_cancel')), quiet: true,
              accessibilityLabel: this.localized($r('app.string.chat_cancel_queue_item'), index + 1),
              available: this.cancelEnabled(), onAction: () => this.onCancel(item.requestId) })
          }
          if (queueCanDismiss(item)) {
            FormAction({ actionId: 'queue-dismiss-' + item.requestId, label: this.localized($r('app.string.chat_queue_remove')), quiet: true,
              accessibilityLabel: this.localized($r('app.string.chat_remove_queue_record'), index + 1),
              available: this.dismissSupported && this.cancelEnabled(), busy: this.dismissingId === item.requestId,
              onAction: () => { this.dismissEntry(item.requestId); } })
          }
          if (queueCanRestore(item)) {
            FormAction({ actionId: 'queue-edit-' + item.requestId, label: this.localized($r('app.string.chat_queue_edit')), icon: 'edit',
              available: !this.busy && !this.dismissingId, onAction: () => this.editEntry(item) })
          }
        }
      }.width('100%')
      if (this.dismissErrorId === item.requestId) {
        FormFeedback({ message: this.localized($r('app.string.chat_queue_dismiss_failed')), error: true })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: ComponentMetrics.spaceLg, bottom: ComponentMetrics.spaceLg })
  }
  @Builder private details() {
    Column() {
      Row({ space: ComponentMetrics.spaceSm }) {
        Text($r('app.string.chat_queue_title')).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Text(String(this.rows().length)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
        Blank()
        IconButton({ buttonId: 'queue-sheet-close', icon: 'close', label: this.localized($r('app.string.chat_close_queued_messages')),
          onAction: () => { this.opened = false; } })
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      Scroll(this.queueScroller) {
        Column() {
          ForEach(this.rows(), (item: AgentQueuedMessage, index: number) => {
            this.queueItem(item, index)
            if (index < this.rows().length - 1) Divider().color($r('app.color.divider_color'))
          }, (item: AgentQueuedMessage) => item.requestId + ':' + item.status + ':' + item.mode)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').constraintSize({ maxHeight: sessionPanelScrollHeight(this.availableHeight, 100) }).scrollBar(BarState.Auto)
    }.width('100%').padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceSm })
      .backgroundColor($r('app.color.panel_background'))
  }
  build() {
    Column() {
      if (this.rows().length > 0) {
        Row({ space: 0 }) {
          Button({ type: ButtonType.Normal, stateEffect: false }) {
            Row({ space: ComponentMetrics.spaceSm }) {
              WorkbenchIcon({ name: 'history', iconSize: ComponentMetrics.iconInline, color: this.accent })
              Text(this.summaryLabel()).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor(this.accent).maxLines(1)
              Text(queuePreview(this.queue)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              WorkbenchIcon({ name: 'chevron-right', iconSize: ComponentMetrics.iconInline, color: this.accent })
            }.width('100%')
          }.id('conversation-queue').layoutWeight(1).constraintSize({ minHeight: ComponentMetrics.touchSize })
            .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceSm }).backgroundColor(Color.Transparent)
            .accessibilityText(this.localized($r('app.string.chat_queue_accessibility'), this.summaryLabel(), queuePreview(this.queue)))
            .onClick(() => this.opened = true)
          if (this.steerable()) {
            FormAction({ actionId: 'conversation-queue-steer', label: this.localized($r('app.string.chat_steer')), quiet: true,
              available: this.cancelEnabled(), busy: !!this.steeringId, onAction: () => { this.steerEntry(); } })
              .margin({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceMd })
          }
        }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).backgroundColor(this.accentBackground)
          .borderRadius(ComponentMetrics.controlRadius)
        if (this.steerErrorId && this.steerable()?.requestId === this.steerErrorId) {
          FormFeedback({ message: this.localized($r('app.string.chat_queue_steer_failed')), error: true })
            .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd })
        }
      }
    }.width('100%')
      .bindSheet(this.opened, this.details, {
        preferType: this.narrow() ? SheetType.BOTTOM : SheetType.POPUP,
        width: sessionPanelWidth(this.availableWidth), height: SheetSize.FIT_CONTENT,
        showClose: false, dragBar: this.narrow(), backgroundColor: $r('app.color.panel_background'),
        enableOutsideInteractive: false, maskColor: '#30000000',
        onDisappear: () => this.sheetClosed(),
        onWillDismiss: (action: DismissSheetAction) => { this.opened = false; action.dismiss(); }
      })
  }
}
