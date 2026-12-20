import { FormAction } from '../../../shared/components/FormAction';
import { localized } from '../../../shared/i18n/Localization';
import { ChatMessageState } from '../model/MarkdownPresentation';
import { ChatErrorDetails } from './ChatErrorDetails';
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
  @Prop failureCode: string = '';
  onAccounts: () => void = (): void => {};
  @Prop recovery: boolean = false;
  @Prop recoveryEnabled: boolean = false;
  onContinue: () => void = (): void => {};
  @Prop taskId: string = '';
  @Prop sendingId: string = '';
  @Prop sentIds: string[] = [];
  onFeedback: (target: FeedbackTarget) => void = (): void => {};
  onBeforeResize: () => void = (): void => {};
  onContentChanged: () => void = (): void => {};
  private reportId(): string { return messageFeedbackId(this.taskId, this.message.id, this.message.piEntryId); }
  private needsAccount(): boolean {
    return this.failureCode === 'AUTH_FAILED' || this.failureCode === 'INVALID_CREDENTIAL' || this.failureCode === 'CREDENTIAL_EXPIRED';
  }
  private title(): Resource {
    if (this.needsAccount()) return $r('app.string.chat_model_auth_failed');
    switch (this.failureCode) {
      case 'PROVIDER_RATE_LIMIT': return $r('app.string.chat_rate_limited');
      case 'PROVIDER_UNAVAILABLE': return $r('app.string.chat_provider_unavailable');
      case 'NETWORK_ERROR': return $r('app.string.chat_network_interrupted');
      case 'CONTEXT_LIMIT': return $r('app.string.chat_context_limit');
      case 'RECOVERY_CONFLICT': return $r('app.string.chat_recovery_conflict');
      default: return $r('app.string.chat_this_turn_did_not_finish');
    }
  }
  private toggle(): void {
    this.onBeforeResize();
    this.message.errorExpanded = !this.message.errorExpanded;
    this.onContentChanged();
  }

  @Builder private disclosure() {
    FormAction({ actionId: 'message-error-toggle-' + this.message.id, compact: true, quiet: true,
      icon: this.message.errorExpanded ? 'chevron-up' : 'chevron-down',
      label: this.localized(this.message.errorCollapsed ? $r('app.string.chat_this_turn_did_not_finish') :
        this.message.errorExpanded ? $r('app.string.chat_collapse_details') : $r('app.string.chat_view_error_details')),
      accessibilityLabel: this.localized(this.message.errorExpanded ?
        $r('app.string.chat_collapse_error_details') : $r('app.string.chat_expand_error_details')),
      onAction: () => this.toggle() })
  }

  build() {
    Column({ space: M.spaceXs }) {
      if (this.message.errorCollapsed && !this.recovery) {
        this.disclosure()
      } else {
        Row({ space: M.spaceSm }) {
          WorkbenchIcon({ name: 'alert', iconSize: M.iconInline, color: $r('app.color.warning_color') })
          Text(this.title()).fontSize(M.typeBody).lineHeight(M.lineBody)
            .fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        }.width('100%')
        Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
          if (this.needsAccount()) {
            FormAction({ actionId: 'message-model-accounts', label: this.localized($r('app.string.chat_sign_in_action')),
              icon: 'key', compact: true, emphasized: true, onAction: this.onAccounts })
          }
          if (this.recovery && this.failureCode !== 'RECOVERY_CONFLICT') {
            FormAction({ actionId: 'conversation-continue', label: this.localized($r('app.string.chat_continue_execution')),
              icon: 'play', compact: true, quiet: this.needsAccount(), emphasized: !this.needsAccount(), available: this.recoveryEnabled,
              onAction: () => { if (this.recoveryEnabled) this.onContinue(); } })
          }
          this.disclosure()
        }.width('100%').padding({ left: M.iconInline + M.spaceSm })
      }
      if (this.message.errorExpanded) {
        ChatErrorDetails({ textId: 'message-error-' + this.message.id, detail: this.message.error,
          groupedSelection: this.groupedSelection, reportId: this.reportId(), sendingId: this.sendingId,
          sentIds: this.sentIds, onFeedback: this.onFeedback })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
      .padding(this.message.errorCollapsed && !this.message.errorExpanded ? 0 : M.spaceMd)
      .borderRadius(M.surfaceRadius)
      .backgroundColor(this.message.errorCollapsed && !this.message.errorExpanded ? Color.Transparent : $r('app.color.component_inset'))
      .border({ width: this.message.errorCollapsed && !this.message.errorExpanded ? 0 : 0.5, color: $r('app.color.subtle_border') })
  }
}
