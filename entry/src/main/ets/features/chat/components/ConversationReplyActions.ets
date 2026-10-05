import { pasteboard } from '@kit.BasicServicesKit';
import { ChatMessageState, assistantReplyText } from '../model/MarkdownPresentation';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

@Component
export struct ConversationReplyActions {
  @ObjectLink @Watch('messageChanged') message: ChatMessageState;
  @Prop recovery: boolean = false;
  @Prop recoveryEnabled: boolean = false;
  @Prop retryEnabled: boolean = false;
  onContinue: () => void = () => {};
  onRetry: () => void = () => {};
  @State private copied: boolean = false;
  @State private copying: boolean = false;
  private alive: boolean = false;
  private generation: number = 0;
  private copiedTimer: number = -1;
  private sourceId: string = '';
  private sourceText: string = '';

  aboutToAppear(): void { this.alive = true; this.messageChanged(); }
  aboutToDisappear(): void {
    this.alive = false; this.generation++; this.copying = false; this.resetFeedback();
  }
  private resetFeedback(): void {
    this.copied = false;
    if (this.copiedTimer !== -1) clearTimeout(this.copiedTimer);
    this.copiedTimer = -1;
  }
  private messageChanged(): void {
    const text = assistantReplyText(this.message);
    if (this.sourceId === this.message.id && this.sourceText === text) return;
    this.sourceId = this.message.id; this.sourceText = text; this.resetFeedback();
  }
  private async copyReply(): Promise<void> {
    if (!this.alive || this.copying) return;
    const id = this.message.id;
    const text = assistantReplyText(this.message);
    if (!text.trim()) return;
    const generation = ++this.generation;
    this.copying = true; this.resetFeedback();
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      // A streamed reply or remounted row may have changed while the system clipboard was busy.
      if (!this.alive || generation !== this.generation || id !== this.message.id || text !== assistantReplyText(this.message)) return;
      this.copied = true;
      this.copiedTimer = setTimeout((): void => {
        if (this.alive && generation === this.generation) { this.copied = false; this.copiedTimer = -1; }
      }, 1800);
    } catch (_) {
      if (this.alive && generation === this.generation && id === this.message.id) {
        try { this.getUIContext().getPromptAction().showToast({ message: '复制失败，请重试', duration: 2000 }); } catch (_) {}
      }
    } finally {
      if (this.alive && generation === this.generation) this.copying = false;
    }
  }
  private retryHint(): void {
    try { this.getUIContext().getPromptAction().showToast({ message: '重新执行本轮', duration: 2000 }); } catch (_) {}
  }

  build() {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
      if (this.recovery) {
        Row({ space: ComponentMetrics.spaceSm }) {
          Text(this.message.error || this.message.status === 'failed' ? '执行失败' : '已停止')
            .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
          Button({ type: ButtonType.Normal }) {
            Row({ space: ComponentMetrics.spaceXs }) {
              WorkbenchIcon({ name: 'play', iconSize: 14, color: $r('app.color.text_primary') })
              Text('继续').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary'))
            }.constraintSize({ minHeight: 28 }).padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(ComponentMetrics.chipRadius).backgroundColor($r('app.color.component_inset'))
          }.id('conversation-continue').constraintSize({ minHeight: ComponentMetrics.touchSize, minWidth: ComponentMetrics.touchSize })
            .padding({ top: 4, bottom: 4 }).backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius)
            .enabled(this.recoveryEnabled).opacity(this.recoveryEnabled ? 1 : 0.38)
            .accessibilityText('继续未完成的任务').onClick(() => { if (this.recoveryEnabled) this.onContinue(); })
        }.margin({ right: ComponentMetrics.spaceXs })
        Button({ type: ButtonType.Normal }) {
          WorkbenchIcon({ name: 'refresh', iconSize: ComponentMetrics.iconInline, color: $r('app.color.text_secondary') })
        }.id('conversation-retry').width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).padding(0)
          .backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius)
          .enabled(this.retryEnabled).opacity(this.retryEnabled ? 1 : 0.38)
          .accessibilityText('重新执行本轮').accessibilityDescription('重新发送最后一条消息，替换本轮回复')
          .onClick(() => { if (this.retryEnabled) this.onRetry(); })
          .gesture(LongPressGesture({ repeat: false }).onAction(() => this.retryHint()))
      }
      if (assistantReplyText(this.message).trim()) {
        Button({ type: ButtonType.Normal }) {
          if (this.recovery) {
            WorkbenchIcon({ name: this.copied ? 'check' : 'copy', iconSize: ComponentMetrics.iconInline,
              color: this.copying ? $r('app.color.text_muted') : $r('app.color.text_secondary') })
          } else {
            ActionLabel({ label: this.copying ? '复制中' : this.copied ? '已复制' : '复制回答',
              icon: this.copied ? 'check' : 'copy', textSize: ComponentMetrics.typeCaption, iconSize: ComponentMetrics.iconInline,
              color: this.copying ? $r('app.color.text_muted') : $r('app.color.text_secondary') })
          }
        }.id('reply-copy-' + this.message.id)
          .constraintSize({ minHeight: ComponentMetrics.touchSize, minWidth: ComponentMetrics.touchSize, maxWidth: '100%' })
          .padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm })
          .borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent).enabled(!this.copying)
          .accessibilityText(this.copying ? '正在复制回答' : this.copied ? '回答已复制' : '复制完整回答')
          .onClick(() => this.copyReply())
      }
    }.width('100%')
  }
}
