import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

@Component
export struct FeedbackAction {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop reportId: string = '';
  @Prop sendingId: string = '';
  @Prop sentIds: string[] = [];
  onSubmit: () => void = (): void => {};
  private sent(): boolean { return this.sentIds.includes(this.reportId); }
  private requestSubmit(): void {
    if (!this.reportId || this.sendingId || this.sent()) return;
    const reportId = this.reportId;
    this.getUIContext().showAlertDialog({
      title: this.localized($r('app.string.settings_diagnostics_consent_title')),
      message: this.localized($r('app.string.settings_diagnostics_manual_consent')),
      primaryButton: { value: this.localized($r('app.string.settings_diagnostics_agree_send')), action: (): void => {
        if (this.reportId === reportId && !this.sendingId && !this.sent()) this.onSubmit();
      } },
      secondaryButton: { value: this.localized($r('app.string.settings_diagnostics_cancel')), action: (): void => {} }
    });
  }
  build() {
    Button(this.sent() ? this.localized($r('app.string.settings_reported_435')) : this.sendingId === this.reportId ? this.localized($r('app.string.settings_sending_436')) : this.localized($r('app.string.settings_send_feedback_437')), { type: ButtonType.Normal })
      .id('feedback-action-' + this.reportId).constraintSize({ minHeight: M.touchSize, minWidth: M.touchSize })
      .fontSize(M.typeCaption).backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
      .enabled(!!this.reportId && !this.sendingId && !this.sent())
      .accessibilityDescription(this.sent() ? this.localized($r('app.string.settings_diagnostics_for_this_error_have_been_submitted_438')) : this.localized($r('app.string.settings_upload_redacted_errors_and_runtime_information_to_help_investigat_439')))
      .onClick((): void => this.requestSubmit())
  }
}
