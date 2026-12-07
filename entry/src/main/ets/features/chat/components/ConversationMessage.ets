import { groupedSelectionCopy, localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';
import { localized } from '../../../shared/i18n/Localization';
import { pasteboard } from '@kit.BasicServicesKit';
import { ChatMessageState, ChatContentBlockState, assistantReplyText } from '../model/MarkdownPresentation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { IconButton } from '../../../shared/components/IconButton';
import { ChatTextSelectionOwner } from '../service/ChatTextSelection';
import { ConversationContentBlock } from './ConversationContentBlock';
import { ConversationReplyActions } from './ConversationReplyActions';
import { ConversationAttachment } from '../model/ConversationPresentation';
import { AgentDetail } from '../../../core/agent/AgentProtocol';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { StatusChip } from '../../../shared/components/StatusChip';
import { ChatImageAttachment } from './ChatImageAttachment';
import { ConversationError } from './ConversationError';
import { FeedbackTarget } from '../../settings/model/FeedbackTarget';

@Component
export struct ConversationMessage {
  @Prop groupedSelection: boolean = false;
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @ObjectLink message: ChatMessageState;
  @Prop forkEnabled: boolean = false;
  @Prop forkVisible: boolean = true;
  @Prop editVisible: boolean = false;
  @Prop editEnabled: boolean = false;
  onEdit: () => void = () => {};
  @State private copied: boolean = false;
  onFork: () => void = () => {};
  onFeedback: (target: FeedbackTarget) => void = () => {};
  @Prop taskId: string = '';
  @Prop feedbackSendingId: string = '';
  @Prop feedbackSentIds: string[] = [];
  onBeforeResize: () => void = (): void => {};
  onReadDetail: (ref: string, field: string, offset: number) => Promise<AgentDetail> = async () => { throw new Error(this.localized($r('app.string.chat_connect_to_the_chat_first'))); };
  private copiedTimer: number = -1;
  private alive: boolean = true;
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
  aboutToAppear(): void { this.alive = true; }
  aboutToDisappear(): void {
    this.alive = false; this.copied = false;
    this.selections.dispose();
    if (this.copiedTimer !== -1) clearTimeout(this.copiedTimer);
  }
  private async copyMessage(): Promise<void> {
    const id = this.message.id;
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.message.text));
      if (!this.alive || this.message.id !== id) return;
      this.copied = true;
      if (this.copiedTimer !== -1) clearTimeout(this.copiedTimer);
      this.copiedTimer = setTimeout((): void => { this.copied = false; this.copiedTimer = -1; }, 1800);
    } catch (_) {
      if (!this.alive) return;
      try { this.getUIContext().getPromptAction().showToast({ message: this.localized($r('app.string.chat_could_not_copy_try_again')), duration: 2000 }); } catch (_) {}
    }
  }
  private async showFile(file: ConversationAttachment): Promise<void> {
    try {
      await this.getUIContext().getPromptAction().showDialog({ title: file.name, message: file.path,
        buttons: [{ text: this.localized($r('app.string.chat_close')), color: $r('app.color.text_primary') }] });
    } catch (_) {}
  }
  @Builder private attachments() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.message.attachments, (file: ConversationAttachment) => {
        if (file.mimeType) {
          ChatImageAttachment({ imageId: file.id, name: file.name, source: file.source, detailRef: file.detailRef,
            onRead: this.onReadDetail }).margin({ right: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
        } else {
          Button({ type: ButtonType.Normal, stateEffect: false }) {
            Row({ space: 6 }) {
              WorkbenchIcon({ name: 'file', iconSize: ComponentMetrics.iconInline })
              Text(file.name).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary'))
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: 180 })
            }.padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm })
          }.constraintSize({ minHeight: ComponentMetrics.touchSize }).padding(0).borderRadius(ComponentMetrics.controlRadius)
            .backgroundColor($r('app.color.component_inset')).accessibilityText(this.localized($r('app.string.chat_view_attachment_named'), file.name))
            .margin({ right: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm }).onClick(() => this.showFile(file))
        }
      }, (file: ConversationAttachment) => file.id + ':' + file.detailRef)
    }.width('100%').padding({ top: ComponentMetrics.spaceSm })
  }
  build() {
    if (this.message.role === 'user') {
      Row() {
        Column({ space: 2 }) {
          Column({ space: 0 }) {
            if (this.message.text) Text(this.message.text, { controller: this.selections.controller() }).fontSize(ComponentMetrics.typeBody).lineHeight(21)
              .constraintSize({ maxWidth: '100%' })
              .fontColor($r('app.color.message_user_text')).copyOption(CopyOptions.LocalDevice)
              .attributeModifier(this.groupedSelection ? groupedSelectionCopy : localSelectionCopy)
              .onTextSelectionChange((start: number, end: number) => this.selections.changed('text', start, end))
            if (this.message.attachments.length > 0) this.attachments()
          }.constraintSize({ maxWidth: '100%' }).alignItems(HorizontalAlign.Start).padding({ left: 12, right: 12, top: 10, bottom: 10 })
            .borderRadius(16).backgroundColor($r('app.color.message_user_background'))
            .border({ width: 0.5, color: $r('app.color.subtle_border') })
          Row({ space: 0 }) {
            Blank()
            if (this.message.time) {
              Text(this.message.time).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
                .margin({ right: ComponentMetrics.spaceXs })
            }
            IconButton({ buttonId: 'message-copy-' + this.message.id, icon: this.copied ? 'check' : 'copy',
              iconSize: ComponentMetrics.iconInline,
              label: this.copied ? this.localized($r('app.string.chat_message_copied')) : this.localized($r('app.string.chat_copy_this_message')),
              onAction: () => { this.copyMessage(); } })
            if (this.editVisible) {
              IconButton({ buttonId: 'message-edit-' + this.message.id, icon: 'edit', iconSize: ComponentMetrics.iconInline,
                available: this.editEnabled,
                label: this.editEnabled ? this.localized($r('app.string.chat_edit_the_last_message_and_resend')) : this.localized($r('app.string.chat_finish_the_current_task_before_editing_the_last_message')),
                onAction: () => { if (this.editEnabled) this.onEdit(); } })
            }
            if (this.forkVisible) {
              IconButton({ buttonId: 'message-fork-' + this.message.id, icon: 'fork', iconSize: ComponentMetrics.iconInline,
                available: this.forkEnabled,
                label: this.forkEnabled ? this.localized($r('app.string.chat_fork_from_this_message')) : this.localized($r('app.string.chat_fork_chat_currently_unavailable')),
                onAction: () => { if (this.forkEnabled) this.onFork(); } })
            }
          }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
        }.width('84%').constraintSize({ maxWidth: 680 }).alignItems(HorizontalAlign.End)
      }.width('100%').justifyContent(FlexAlign.End)
    } else if (this.message.role === 'system') {
      Text(this.message.text, { controller: this.selections.controller() }).width('100%').fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        .padding({ top: 3, bottom: 3 }).copyOption(CopyOptions.LocalDevice)
        .attributeModifier(this.groupedSelection ? groupedSelectionCopy : localSelectionCopy)
        .onTextSelectionChange((start: number, end: number) => this.selections.changed('text', start, end))
    } else if (this.message.blocks.length > 0 || this.message.error || this.message.status === 'interrupted') {
      Column({ space: 7 }) {
        Row({ space: 7 }) {
          Image($r('app.media.agentgo_brand')).width(20).height(20).objectFit(ImageFit.Contain)
            .borderRadius(ComponentMetrics.chipRadius).clip(true).draggable(false).accessibilityLevel('no')
          Text($r('app.string.EntryAbility_label')).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
          if (this.message.blocks.length > 0) {
            StatusChip({ label: this.localized($r('app.string.chat_ai_generated')) }).id('ai-generated-' + this.message.id)
          }
          Blank()
          Text(this.message.time).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
        }.width('100%')
        ForEach(this.message.blocks, (block: ChatContentBlockState) => {
          ConversationContentBlock({ groupedSelection: this.groupedSelection, block: block, onBeforeResize: () => this.onBeforeResize() })
        }, (block: ChatContentBlockState) => block.id)
        if (this.message.error) {
          ConversationError({ groupedSelection: this.groupedSelection, message: this.message, taskId: this.taskId, sendingId: this.feedbackSendingId,
            sentIds: this.feedbackSentIds, onFeedback: this.onFeedback, onBeforeResize: this.onBeforeResize })
        } else if (this.message.status === 'interrupted')
          Text($r('app.string.chat_this_turn_was_interrupted')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
        if (assistantReplyText(this.message).trim().length > 0) {
          ConversationReplyActions({ message: this.message })
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 6, bottom: 8 })
    }
  }
}
