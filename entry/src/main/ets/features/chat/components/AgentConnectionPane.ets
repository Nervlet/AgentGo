import { localized } from '../../../shared/i18n/Localization';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { FeedbackAction } from '../../settings/components/FeedbackAction';
import { FeedbackTarget } from '../../settings/model/FeedbackTarget';

/** Compact connection state inside the conversation; SSH trust/authentication stays with the parent. */
@Component
export struct AgentConnectionPane {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop status: string = '';
  @Prop error: string = '';
  @Prop connected: boolean = false;
  @Prop busy: boolean = false;
  @Prop feedbackId: string = '';
  @Prop feedbackSendingId: string = '';
  @Prop feedbackSentIds: string[] = [];
  @Prop accountName: string = '';
  onConnect: () => void = (): void => {};
  onAccounts: () => void = (): void => {};
  onFeedback: (target: FeedbackTarget) => void = (): void => {};

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        WorkbenchIcon({ name: 'server', iconSize: 16, color: $r('app.color.text_secondary') })
        Text(this.status || this.localized($r('app.string.chat_disconnected'))).id('agent-connection-status').fontSize(12).lineHeight(17).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.busy) LoadingProgress().width(20).height(20)
        else if (!this.connected) {
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: this.error ? this.localized($r('app.string.chat_retry_connection')) : this.localized($r('app.string.chat_connect_agent')), icon: 'link', textSize: 12 })
          }.id('agent-connect').height(44).fontSize(12)
            .padding({ left: 12, right: 12 }).borderRadius(8).backgroundColor($r('app.color.raised_background'))
            .fontColor($r('app.color.text_primary')).onClick(this.onConnect)
        }
      }.width('100%').constraintSize({ minHeight: 44 })
      if (!this.accountName) {
        Button({ type: ButtonType.Normal }) {
          ActionLabel({ label: this.localized($r('app.string.chat_configure_model_providers')), icon: 'plus' })
        }.id('agent-setup-account').height(44).fontSize(13)
          .width('100%').borderRadius(8).backgroundColor($r('app.color.raised_background'))
          .fontColor($r('app.color.text_primary')).enabled(!this.busy).onClick(this.onAccounts)
      }
      if (this.error && !this.busy) {
        Text(this.error).id('agent-connection-error').fontSize(12).lineHeight(18).fontColor($r('app.color.error_color'))
          .width('100%').copyOption(CopyOptions.InApp)
        FeedbackAction({ reportId: this.feedbackId, sendingId: this.feedbackSendingId, sentIds: this.feedbackSentIds,
          onSubmit: () => this.onFeedback({ id: this.feedbackId, message: this.error }) })
      }
    }.width('100%').padding({ left: 4, right: 4, bottom: 4 }).alignItems(HorizontalAlign.Start)
  }
}
