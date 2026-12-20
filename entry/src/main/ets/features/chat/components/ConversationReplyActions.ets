import { localized } from '../../../shared/i18n/Localization';
import { pasteboard } from '@kit.BasicServicesKit';
import { ChatMessageState, assistantReplyText } from '../model/MarkdownPresentation';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { FormAction } from '../../../shared/components/FormAction';
import { IconButton } from '../../../shared/components/IconButton';

@Component
export struct ConversationReplyActions {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @ObjectLink @Watch('messageChanged') message: ChatMessageState;
  @Prop recovery: boolean = false;
  @Prop recoveryEnabled: boolean = false;
  onQuoteReply?: (text: string, side: boolean) => void;
  onContinue: () => void = () => {};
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
      const labeledText = this.localized($r('app.string.chat_ai_generated_copy'), text);
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, labeledText));
      // A streamed reply or remounted row may have changed while the system clipboard was busy.
      if (!this.alive || generation !== this.generation || id !== this.message.id || text !== assistantReplyText(this.message)) return;
      this.copied = true;
      this.copiedTimer = setTimeout((): void => {
        if (this.alive && generation === this.generation) { this.copied = false; this.copiedTimer = -1; }
      }, 1800);
    } catch (_) {
      if (this.alive && generation === this.generation && id === this.message.id) {
        try { this.getUIContext().getPromptAction().showToast({ message: this.localized($r('app.string.chat_could_not_copy_try_again')), duration: 2000 }); } catch (_) {}
      }
    } finally {
      if (this.alive && generation === this.generation) this.copying = false;
    }
  }
  build() {
    // The same icon row as user messages, left-aligned under the reply; a failed or stopped turn leads with recovery.
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
      if (this.recovery && !this.message.error) {
        Text(this.message.status === 'failed' ? this.localized($r('app.string.chat_execution_failed')) : this.localized($r('app.string.chat_stopped')))
          .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).margin({ right: ComponentMetrics.spaceSm })
        FormAction({ actionId: 'conversation-continue', label: this.localized($r('app.string.chat_continue_execution')), icon: 'play',
          compact: true, emphasized: true, available: this.recoveryEnabled, onAction: () => { if (this.recoveryEnabled) this.onContinue(); } })
          .margin({ right: ComponentMetrics.spaceXs })
      }
      if (assistantReplyText(this.message).trim()) {
        IconButton({ buttonId: 'reply-copy-' + this.message.id, icon: this.copied ? 'check' : 'copy',
          iconSize: ComponentMetrics.iconSmall, subtleHover: true, available: !this.copying,
          label: this.copying ? this.localized($r('app.string.chat_copying_reply')) : this.copied ? this.localized($r('app.string.chat_reply_copied')) : this.localized($r('app.string.chat_copy_full_reply')),
          onAction: () => { this.copyReply(); } })
        if (this.onQuoteReply) {
          IconButton({ buttonId: 'reply-quote-' + this.message.id, icon: 'quote', iconSize: ComponentMetrics.iconSmall, subtleHover: true,
            label: this.localized($r('app.string.chat_quote_into_draft')), onAction: () => this.onQuoteReply?.(assistantReplyText(this.message), false) })
          IconButton({ buttonId: 'reply-side-' + this.message.id, icon: 'messages', iconSize: ComponentMetrics.iconSmall, subtleHover: true,
            label: this.localized($r('app.string.wb_ask_side')), onAction: () => this.onQuoteReply?.(assistantReplyText(this.message), true) })
        }
      }
    }.width('100%')
  }
}
