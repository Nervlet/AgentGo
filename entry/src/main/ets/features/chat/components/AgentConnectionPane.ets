import { HiShellStart } from '../../connections/components/HiShellStart';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { IconButton } from '../../../shared/components/IconButton';
import { localized } from '../../../shared/i18n/Localization';
import { FormAction } from '../../../shared/components/FormAction';
import { ChatErrorDetails } from './ChatErrorDetails';
import { FeedbackTarget } from '../../settings/model/FeedbackTarget';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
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
  @Prop hiShellOffline: boolean = false;
  @Prop sshDisconnected: boolean = false;
  @Prop hasDraft: boolean = false;
  @Prop @Watch('resetDetails') feedbackId: string = '';
  @Prop feedbackSendingId: string = '';
  @Prop feedbackSentIds: string[] = [];
  @Prop accountName: string = '';
  onConnect: () => void = (): void => {};
  onAccounts: () => void = (): void => {};
  onFeedback: (target: FeedbackTarget) => void = (): void => {};

  private resetDetails(): void { this.detailsOpen = false; }
  private failed(): boolean { return !!this.error && !this.busy; }
  private signInRequired(): boolean { return this.failed() && this.errorKind === 'auth'; }
  private failedLabel(): Resource {
    if (this.hiShellOffline) return $r('app.string.workspace_native_hishell_offline');
    if (this.errorKind === 'connection' && this.sshDisconnected) return $r('app.string.chat_ssh_disconnected');
    return agentErrorLabel(this.errorKind);
  }
  private hint(): Resource {
    if (this.signInRequired()) return this.hasDraft ? $r('app.string.chat_login_draft') : $r('app.string.chat_login_hint');
    return this.hasDraft ? $r('app.string.chat_reconnect_draft') : $r('app.string.chat_reconnect_hint');
  }
  private reconnectable(): boolean {
    return !this.connected || this.errorKind === 'connection';
  }
  @Builder private connectionAction() {
    if (this.busy) {
      LoadingProgress().width(M.iconInline).height(M.iconInline)
    } else if (this.signInRequired()) {
      FormAction({ actionId: 'agent-sign-in', icon: 'key', compact: true, emphasized: true,
        label: this.localized($r('app.string.chat_sign_in_action')), onAction: () => this.onAccounts() })
    } else if (!this.connected || (this.failed() && this.reconnectable())) {
      FormAction({ actionId: 'agent-connect', icon: this.failed() ? 'refresh' : 'link',
        compact: true, quiet: !this.failed(), emphasized: this.failed(),
        label: this.localized(this.failed() ? $r('app.string.chat_retry_connection') : $r('app.string.chat_connect_agent')),
        onAction: () => this.onConnect() })
    }
  }
  build() {
    Column({ space: M.spaceXs }) {
      if (this.failed()) {
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Center }) {
          Row() {
            WorkbenchIcon({ name: this.signInRequired() ? 'key' : this.sshDisconnected ? 'unlink' : 'alert',
              iconSize: M.iconInline, color: $r('app.color.warning_color') })
            Text(this.failedLabel()).fontSize(M.typeBody).lineHeight(M.lineBody).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary')).margin({ left: M.spaceSm }).flexShrink(1)
            IconButton({ buttonId: 'agent-connection-details', icon: this.detailsOpen ? 'chevron-up' : 'chevron-down',
              label: this.localized(this.detailsOpen ? $r('app.string.chat_collapse_error_details') : $r('app.string.chat_expand_error_details')),
              iconSize: M.iconInline, onAction: () => { this.detailsOpen = !this.detailsOpen; } })
          }.constraintSize({ maxWidth: '100%' })
          this.connectionAction()
        }.width('100%')
        if (this.hiShellOffline && !this.connected) {
          HiShellStart({ retry: true, onReady: () => this.onConnect() })
        } else if (this.signInRequired() || this.reconnectable()) {
          Text(this.hint()).fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
            .margin({ bottom: M.spaceSm })
        }
        if (this.detailsOpen) {
          ChatErrorDetails({ detail: this.error, textId: 'agent-connection-error', bounded: true,
            reportId: this.feedbackId, sendingId: this.feedbackSendingId, sentIds: this.feedbackSentIds, onFeedback: this.onFeedback })
        }
      } else {
        Row({ space: M.spaceSm }) {
          Text(this.status || this.localized($r('app.string.chat_disconnected')))
            .id('agent-connection-status').fontSize(M.typeCaption).lineHeight(M.lineCaption)
            .fontColor($r('app.color.text_secondary')).layoutWeight(1)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          this.connectionAction()
        }.width('100%').constraintSize({ minHeight: M.touchSize })
      }
      if (!this.accountName && !this.signInRequired()) {
        FormAction({ actionId: 'agent-setup-account', icon: 'plus', quiet: true, compact: true,
          label: this.localized($r('app.string.chat_configure_model_providers')),
          available: !this.busy, onAction: () => this.onAccounts() })
      }
    }.width('100%').padding({ left: M.spaceMd, right: M.spaceMd, top: M.spaceXs, bottom: M.spaceXs })
      .alignItems(HorizontalAlign.Start).borderRadius(M.surfaceRadius)
      .backgroundColor(this.failed() ? $r('app.color.component_inset') : Color.Transparent)
      .border({ width: this.failed() ? 0.5 : 0, color: $r('app.color.subtle_border') })
  }
}
