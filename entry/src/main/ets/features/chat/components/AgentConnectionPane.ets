import { localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';
import { localized } from '../../../shared/i18n/Localization';
import { FormAction } from '../../../shared/components/FormAction';
import { FeedbackAction } from '../../settings/components/FeedbackAction';
import { FeedbackTarget } from '../../settings/model/FeedbackTarget';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { AgentErrorKind, agentErrorLabel } from '../../../core/agent/AgentErrorKind';

/** Compact connection state inside the conversation; SSH trust/authentication stays with the parent. */
@Component
export struct AgentConnectionPane {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop status: string = '';
  @Prop @Watch('resetDetails') error: string = '';
  /** Failure bucket from the runtime; reconnect only helps a real transport or setup failure. */
  @Prop errorKind: AgentErrorKind = 'connection';
  @State private detailsOpen: boolean = false;
  @Prop connected: boolean = false;
  @Prop busy: boolean = false;
  @Prop feedbackId: string = '';
  @Prop feedbackSendingId: string = '';
  @Prop feedbackSentIds: string[] = [];
  @Prop accountName: string = '';
  onConnect: () => void = (): void => {};
  onAccounts: () => void = (): void => {};
  onFeedback: (target: FeedbackTarget) => void = (): void => {};

  private resetDetails(): void { this.detailsOpen = false; }
  private failed(): boolean { return !!this.error && !this.busy; }
  private signInRequired(): boolean { return this.failed() && this.errorKind === 'auth'; }
  private failedLabel(): Resource { return agentErrorLabel(this.errorKind); }

  build() {
    Column({ space: ComponentMetrics.spaceXs }) {
      Row({ space: ComponentMetrics.spaceSm }) {
        if (this.failed()) {
          FormAction({ actionId: 'agent-connection-details', label: this.localized(this.failedLabel()),
            accessibilityLabel: this.localized(this.detailsOpen ? $r('app.string.chat_collapse_error_details') : $r('app.string.chat_expand_error_details')),
            icon: this.detailsOpen ? 'chevron-up' : 'chevron-down', quiet: true, destructive: true,
            onAction: () => { this.detailsOpen = !this.detailsOpen; } }).layoutWeight(1)
        } else {
          Text(this.status || this.localized($r('app.string.chat_disconnected')))
            .id('agent-connection-status').fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
            .fontColor($r('app.color.text_secondary')).layoutWeight(1)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.busy) LoadingProgress().width(ComponentMetrics.iconInline).height(ComponentMetrics.iconInline)
        else if (this.signInRequired()) {
          FormAction({ actionId: 'agent-sign-in', icon: 'key', quiet: true,
            label: this.localized($r('app.string.chat_sign_in_action')), onAction: () => this.onAccounts() }).flexShrink(0)
        } else if (this.failed() && this.errorKind === 'run' && this.connected) {
          // The turn failed while the connection is healthy; reconnecting cannot change its outcome.
          Row()
        } else if (!this.connected || this.failed()) {
          FormAction({ actionId: 'agent-connect', icon: 'link', quiet: true,
            label: this.failed() ? this.localized($r('app.string.chat_retry_connection')) : this.localized($r('app.string.chat_connect_agent')),
            onAction: () => this.onConnect() }).flexShrink(0)
        }
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      if (this.failed() && this.detailsOpen) {
        Text(this.error).id('agent-connection-error').width('100%')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
          .fontColor($r('app.color.error_color')).copyOption(CopyOptions.LocalDevice)
          .attributeModifier(localSelectionCopy)
        FeedbackAction({ reportId: this.feedbackId, sendingId: this.feedbackSendingId, sentIds: this.feedbackSentIds,
          onSubmit: () => this.onFeedback({ id: this.feedbackId, message: this.error }) })
      }
      if (!this.accountName) {
        FormAction({ actionId: 'agent-setup-account', icon: 'plus', quiet: true,
          label: this.localized($r('app.string.chat_configure_model_providers')),
          available: !this.busy, onAction: () => this.onAccounts() })
      }
    }.width('100%').padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm })
      .alignItems(HorizontalAlign.Start)
  }
}
