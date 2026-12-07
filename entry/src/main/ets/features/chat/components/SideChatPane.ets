import { localized } from '../../../shared/i18n/Localization';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';
import { ComposerCard } from './ComposerCard';
import { ComposerTextArea } from './ComposerTextArea';
import { ComposerPrimaryAction } from './ComposerPrimaryAction';
import { ConversationListItem } from './ConversationListItem';
import { ConversationListData, ConversationListRow } from '../model/ConversationListData';
import { ChatMessageState, updateChatMessages } from '../model/MarkdownPresentation';
import { SideChatView, SideChatExchange, emptySideChat, sideChatTranscript, SIDE_CHAT_EDITOR_ID, SIDE_QUESTION_MAX } from '../model/SideChat';

@Component
export struct SideChatPane {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop @Watch('viewChanged') view: SideChatView = emptySideChat();
  @Prop @Watch('scheduleLatest') visible: boolean = false;
  @Prop available: boolean = false;
  @Prop unavailable: string = '';
  @State private focused: boolean = false;
  @State private composing: boolean = false;
  private scroller: Scroller = new Scroller();
  private scrollFrame: FrameUpdate = new FrameUpdate(true);
  private scrollPending: boolean = false;
  private transcriptKey: string = '';
  private messages: ChatMessageState[] = [];
  private listData: ConversationListData = new ConversationListData();
  onDraft: (text: string) => void = () => {};
  onSend: () => void = () => {};
  onStop: () => void = () => {};

  private localize(resource: Resource): string {
    this.appLanguageRevision;
    return localized(resource);
  }

  aboutToAppear(): void { this.viewChanged(); }
  aboutToDisappear(): void { this.scrollFrame.cancel(); }

  private viewChanged(): void {
    const key = this.view.taskId + '|' + this.view.requestId + '|' + this.view.turns.map((turn: SideChatExchange): string => turn.id).join('|');
    if (key === this.transcriptKey) return;
    this.transcriptKey = key;
    this.messages = updateChatMessages(this.messages, sideChatTranscript(this.view));
    this.listData.update(this.view.taskId, this.messages);
    this.scrollPending = this.messages.length > 0;
    this.scheduleLatest();
  }

  private scheduleLatest(): void {
    if (!this.visible) { this.scrollFrame.cancel(); return; }
    if (!this.scrollPending) return;
    this.scrollFrame.request(this.getUIContext(), (): void => {
      if (!this.visible || !this.scrollPending) return;
      this.scrollPending = false;
      this.scroller.scrollEdge(Edge.Bottom);
    });
  }

  private canSend(): boolean {
    return this.visible && this.available && !this.view.requestId && !this.composing && !!this.view.draft.trim();
  }

  private submit(taskId: string): void { if (taskId === this.view.taskId && this.canSend()) this.onSend(); }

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

  build() {
    Column() {
      List({ scroller: this.scroller }) {
        if (!this.view.turns.length && !this.view.requestId) {
          ListItem() {
            Text($r('app.string.side_chat_hint')).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
          }
        }
        LazyForEach(this.listData, (row: ConversationListRow) => {
          ListItem() {
            ConversationListItem({ row: row, taskId: this.view.taskId, forkVisible: false })
          }.id('conversation-row-' + row.id).width('100%')
        }, (row: ConversationListRow): string => row.id)
        if (this.view.requestId) {
          ListItem() {
            FormFeedback({ message: this.localize($r('app.string.side_chat_waiting')), neutral: true })
          }.width('100%')
        }
      }.id('side-chat-transcript').cachedCount(3).maintainVisibleContentPosition(true)
        .padding({ left: M.spaceLg, right: M.spaceLg, top: M.spaceSm }).width('100%').layoutWeight(1)
      Column({ space: M.spaceXs }) {
        if (this.error()) FormFeedback({ message: this.error(), error: true })
        else if (this.unavailable && !this.view.requestId) FormFeedback({ message: this.unavailable, neutral: true })
        ComposerCard({ focused: this.focused, cardId: 'side-chat-composer' }) {
          Row() {
            ComposerTextArea({ taskId: this.view.taskId, value: this.view.draft, editorId: SIDE_CHAT_EDITOR_ID,
              keyboardScope: 'side-composer', maxLength: SIDE_QUESTION_MAX, readOnly: !!this.view.requestId,
              placeholder: this.localize($r('app.string.side_chat_placeholder')),
              accessibilityLabel: this.localize($r('app.string.side_chat_placeholder')),
              onDraft: (taskId: string, value: string): void => {
                if (taskId === this.view.taskId && this.visible && !this.view.requestId) this.onDraft(value);
              },
              onFocusChanged: (taskId: string, focused: boolean): void => { if (taskId === this.view.taskId) this.focused = focused; },
              onComposing: (taskId: string, composing: boolean): void => { if (taskId === this.view.taskId) this.composing = composing; },
              onSubmit: (taskId: string): void => this.submit(taskId) }).layoutWeight(1)
            if (this.view.requestId) {
              ComposerPrimaryAction({ buttonId: 'side-chat-stop', icon: 'stop', available: this.visible,
                label: this.localize($r('app.string.side_chat_stop')), onAction: () => { if (this.visible) this.onStop(); } })
            } else {
              ComposerPrimaryAction({ buttonId: 'side-chat-send', available: this.canSend(),
                label: this.localize($r('app.string.side_chat_send')), onAction: () => this.submit(this.view.taskId) })
            }
          }.width('100%').alignItems(VerticalAlign.Bottom).padding({ right: 2, bottom: 2 })
        }
      }.width('100%').padding({ left: M.spaceMd, right: M.spaceMd, bottom: M.spaceSm })
    }.id('side-chat-pane').width('100%').height('100%')
  }
}
