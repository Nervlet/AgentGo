import { groupedSelectionCopy, localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';
import { localized } from '../../../shared/i18n/Localization';
import { ChatMessageState } from '../model/MarkdownPresentation';
import { FeedbackAction } from '../../settings/components/FeedbackAction';
import { FeedbackTarget, messageFeedbackId } from '../../settings/model/FeedbackTarget';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

/** Error ownership follows the message, so pagination and session switches cannot move it into the composer. */
@Component
export struct ConversationError {
  @Prop groupedSelection: boolean = false;
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @ObjectLink message: ChatMessageState;
  @Prop taskId: string = '';
  @Prop sendingId: string = '';
  @Prop sentIds: string[] = [];
  onFeedback: (target: FeedbackTarget) => void = (): void => {};
  onBeforeResize: () => void = (): void => {};
  onContentChanged: () => void = (): void => {};
  private reportId(): string { return messageFeedbackId(this.taskId, this.message.id, this.message.piEntryId); }
  build() {
    Column({ space: 4 }) {
      if (this.message.errorCollapsed) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 6 }) {
            WorkbenchIcon({ name: this.message.errorExpanded ? 'chevron-down' : 'chevron-right', iconSize: 14,
              color: $r('app.color.text_secondary') })
            Text($r('app.string.chat_this_turn_did_not_finish')).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
          }
        }.id('message-error-toggle-' + this.message.id).constraintSize({ minHeight: M.touchSize })
          .backgroundColor(Color.Transparent).accessibilityText(this.message.errorExpanded ? this.localized($r('app.string.chat_collapse_error_details')) : this.localized($r('app.string.chat_expand_error_details')))
          .onClick(() => { this.onBeforeResize(); this.message.errorExpanded = !this.message.errorExpanded; this.onContentChanged(); })
      }
      if (!this.message.errorCollapsed || this.message.errorExpanded) {
        Text(this.message.error).width('100%').fontSize(M.typeCaption).lineHeight(M.lineCaption)
          .fontColor($r('app.color.error_color')).copyOption(CopyOptions.LocalDevice)
          .attributeModifier(this.groupedSelection ? groupedSelectionCopy : localSelectionCopy)
        FeedbackAction({ reportId: this.reportId(), sendingId: this.sendingId, sentIds: this.sentIds,
          onSubmit: () => this.onFeedback({ id: this.reportId(), message: this.message.error }) })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
