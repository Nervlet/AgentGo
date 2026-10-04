import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';

/** Compact connection state inside the conversation; SSH trust/authentication stays with the parent. */
@Component
export struct AgentConnectionPane {
  @Prop status: string = '未连接';
  @Prop error: string = '';
  @Prop connected: boolean = false;
  @Prop busy: boolean = false;
  @Prop feedbackBusy: boolean = false;
  @Prop accountName: string = '';
  onConnect: () => void = (): void => {};
  onAccounts: () => void = (): void => {};
  onFeedback: (message: string) => void = (): void => {};

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        WorkbenchIcon({ name: 'server', iconSize: 16, color: $r('app.color.text_secondary') })
        Text(this.status).id('agent-connection-status').fontSize(12).lineHeight(17).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          .maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.busy) LoadingProgress().width(20).height(20)
        else if (!this.connected) {
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: this.error ? '重试连接' : '连接 Agent', icon: 'link', textSize: 12 })
          }.id('agent-connect').height(44).fontSize(12)
            .padding({ left: 12, right: 12 }).borderRadius(8).backgroundColor($r('app.color.raised_background'))
            .fontColor($r('app.color.text_primary')).onClick(this.onConnect)
        }
      }.width('100%').constraintSize({ minHeight: 44 })
      if (!this.accountName) {
        Button({ type: ButtonType.Normal }) {
          ActionLabel({ label: '配置模型服务', icon: 'plus' })
        }.id('agent-setup-account').height(44).fontSize(13)
          .width('100%').borderRadius(8).backgroundColor($r('app.color.raised_background'))
          .fontColor($r('app.color.text_primary')).enabled(!this.busy).onClick(this.onAccounts)
      }
      if (this.error && !this.busy) {
        Text(this.error).id('agent-connection-error').fontSize(12).lineHeight(18).fontColor($r('app.color.error_color'))
          .width('100%').copyOption(CopyOptions.InApp)
        Button(this.feedbackBusy ? '反馈中…' : '一键反馈', { type: ButtonType.Normal }).id('agent-connection-feedback').height(44)
          .fontSize(12).backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
          .enabled(!this.feedbackBusy).accessibilityDescription('上传脱敏错误和运行信息以协助排查')
          .onClick(() => this.onFeedback(this.error))
      }
    }.width('100%').padding({ left: 4, right: 4, bottom: 4 }).alignItems(HorizontalAlign.Start)
  }
}
