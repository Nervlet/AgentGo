import { SideChatTurn } from '../../../core/agent/AgentProtocol';
import { localized } from '../../../shared/i18n/Localization';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { IconButton } from '../../../shared/components/IconButton';
import { PageHeader } from '../../../shared/components/PageHeader';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { MarkdownMessage } from './MarkdownMessage';
import { SideChatView, emptySideChat, SIDE_QUESTION_MAX } from '../model/SideChat';

@Component
export struct SideChatPane {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop @Watch('scrollToLatest') view: SideChatView = emptySideChat();
  @Prop available: boolean = false;
  @Prop unavailable: string = '';
  private scroller: Scroller = new Scroller();
  private scrollTimer: number = -1;
  private displayedAnswer: string = '';
  private displayedCount: number = -1;
  private displayedQuestion: string = '';
  onDraft: (text: string) => void = () => {};
  onSend: () => void = () => {};
  onStop: () => void = () => {};
  onClose: () => void = () => {};

  private localize(resource: Resource): string {
    this.appLanguageRevision;
    return localized(resource);
  }

  private scrollToLatest(): void {
    const count = this.view.turns.length;
    const answer = this.view.turns[count - 1]?.answer ?? '';
    if (this.displayedCount === count && this.displayedAnswer === answer && this.displayedQuestion === this.view.question) return;
    this.displayedCount = count; this.displayedAnswer = answer; this.displayedQuestion = this.view.question;
    if (this.scrollTimer !== -1) clearTimeout(this.scrollTimer);
    this.scrollTimer = setTimeout(() => { this.scrollTimer = -1; this.scroller.scrollEdge(Edge.Bottom); }, 50);
  }
  aboutToAppear(): void { this.scrollToLatest(); }
  aboutToDisappear(): void { if (this.scrollTimer !== -1) clearTimeout(this.scrollTimer); }

  private error(): string {
    switch (this.view.error) {
      case 'attachments': return this.localize($r('app.string.side_chat_text_only'));
      case 'existing_draft': return this.localize($r('app.string.side_chat_keep_draft'));
      case 'length': return this.localize($r('app.string.side_chat_question_limit'));
      case 'identity': return this.localize($r('app.string.side_chat_sign_in'));
      case 'failed': return this.localize($r('app.string.side_chat_failed'));
      default: return '';
    }
  }

  @Builder private question(text: string) {
    Text(text).fontSize(M.typeBody).lineHeight(M.lineBody).fontColor($r('app.color.text_primary'))
      .width('100%').padding(M.spaceMd).borderRadius(M.controlRadius).backgroundColor($r('app.color.component_chip'))
  }

  build() {
    Column() {
      PageHeader({ level: 3, title: this.localize($r('app.string.side_chat_title')),
        actionId: 'side-chat-close', actionIcon: 'close', actionLabel: this.localize($r('app.string.side_chat_close')), onAction: this.onClose })
      Scroll(this.scroller) {
        Column({ space: M.spaceMd }) {
          if (this.view.turns.length === 0 && !this.view.question) {
            Text($r('app.string.side_chat_hint')).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
          }
          ForEach(this.view.turns, (turn: SideChatTurn) => {
            Column({ space: M.spaceSm }) {
              this.question(turn.question)
              MarkdownMessage({ source: turn.answer }).width('100%')
            }.width('100%')
          }, (turn: SideChatTurn, index: number) => index + ':' + turn.question + ':' + turn.answer)
          if (this.view.question) {
            this.question(this.view.question)
            FormFeedback({ message: this.localize($r('app.string.side_chat_waiting')), neutral: true })
          }
        }.width('100%').padding(M.spaceMd).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').align(Alignment.TopStart)
      Column({ space: M.spaceXs }) {
        if (this.error()) FormFeedback({ message: this.error(), error: true })
        else if (this.unavailable && !this.view.requestId) FormFeedback({ message: this.unavailable, neutral: true })
        Row({ space: M.spaceXs }) {
          TextArea({ text: this.view.draft, placeholder: this.localize($r('app.string.side_chat_placeholder')) })
            .id('side-chat-question').accessibilityText(this.localize($r('app.string.side_chat_placeholder')))
            .fontSize(M.typeBody).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.component_inset'))
            .constraintSize({ minHeight: M.touchSize, maxHeight: M.touchSize * 2 }).layoutWeight(1)
            .maxLength(SIDE_QUESTION_MAX).borderRadius(M.controlRadius).enabled(!this.view.requestId).onChange(this.onDraft)
          if (this.view.requestId) {
            IconButton({ buttonId: 'side-chat-stop', icon: 'stop', label: this.localize($r('app.string.side_chat_stop')), onAction: this.onStop })
          } else {
            IconButton({ buttonId: 'side-chat-send', icon: 'send', label: this.localize($r('app.string.side_chat_send')),
              available: this.available && !!this.view.draft.trim(), onAction: this.onSend })
          }
        }.width('100%').alignItems(VerticalAlign.Bottom)
      }.width('100%').padding(M.spaceSm)
    }.id('side-chat-pane').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
