import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

@Component
export struct FeedbackAction {
  @Prop reportId: string = '';
  @Prop sendingId: string = '';
  @Prop sentIds: string[] = [];
  onSubmit: () => void = (): void => {};
  private sent(): boolean { return this.sentIds.includes(this.reportId); }
  build() {
    Button(this.sent() ? '已反馈' : this.sendingId === this.reportId ? '反馈中…' : '一键反馈', { type: ButtonType.Normal })
      .id('feedback-action-' + this.reportId).constraintSize({ minHeight: M.touchSize, minWidth: M.touchSize })
      .fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
      .enabled(!!this.reportId && !this.sendingId && !this.sent())
      .accessibilityDescription(this.sent() ? '这条错误的诊断信息已提交' : '上传脱敏错误和运行信息以协助排查')
      .onClick(this.onSubmit)
  }
}
