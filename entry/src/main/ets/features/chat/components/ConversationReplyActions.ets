import { pasteboard } from '@kit.BasicServicesKit';
import { ChatMessageState, assistantReplyText } from '../model/MarkdownPresentation';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';

@Component
export struct ConversationReplyActions {
  @ObjectLink @Watch('messageChanged') message: ChatMessageState;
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

  build() {
    Row() {
      Button({ type: ButtonType.Normal }) {
        ActionLabel({ label: this.copying ? '复制中' : this.copied ? '已复制' : '复制回答',
          icon: this.copied ? 'check' : 'copy', textSize: ComponentMetrics.typeCaption, iconSize: ComponentMetrics.iconInline,
          color: this.copying ? $r('app.color.text_muted') : $r('app.color.text_secondary') })
      }.id('reply-copy-' + this.message.id)
        .constraintSize({ minHeight: ComponentMetrics.touchSize, minWidth: ComponentMetrics.touchSize, maxWidth: '100%' })
        .padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm })
        .borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent).enabled(!this.copying)
        .accessibilityText(this.copying ? '正在复制回答' : this.copied ? '回答已复制' : '复制完整回答')
        .onClick(() => this.copyReply())
    }.width('100%').justifyContent(FlexAlign.Start)
  }
}
