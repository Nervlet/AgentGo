import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { FormAction } from '../../../shared/components/FormAction';
import { IconButton } from '../../../shared/components/IconButton';
import { FormFeedback } from '../../../shared/components/FormFeedback';

/** A nonmodal guide card. Only its own bounds receive input; the conversation remains interactive. */
@Component
export struct FirstRunGuide {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop step: number = 1;
  @Prop busy: boolean = false;
  @Prop configured: boolean = false;
  @Prop error: string = '';
  onConfigure: () => void = (): void => {};
  onSkip: () => void = (): void => {};
  onClose: () => void = (): void => {};
  onBack: () => void = (): void => {};

  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }
  private actionLabel(): string {
    if (this.configured) return this.localized(this.step === 1 ? $r('app.string.first_run_next') : $r('app.string.first_run_done'));
    return this.localized(this.step === 1 ? $r('app.string.first_run_add_ssh') : $r('app.string.first_run_add_model'));
  }

  build() {
    Column({ space: M.spaceSm }) {
      Row({ space: M.spaceSm }) {
        if (this.step === 2) {
          IconButton({ buttonId: 'first-run-back', icon: 'chevron-left', label: this.localized($r('app.string.first_run_back')),
            available: !this.busy, onAction: this.onBack })
        }
        Text(this.localized($r('app.string.first_run_progress'), this.step, 2)).layoutWeight(1)
          .fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
        IconButton({ buttonId: 'first-run-close', icon: 'close', label: this.localized($r('app.string.first_run_close')),
          available: !this.busy, onAction: this.onClose })
      }.width('100%')
      Text(this.localized(this.step === 1 ? $r('app.string.first_run_ssh_title') : $r('app.string.first_run_model_title')))
        .width('100%').fontSize(M.typeHeading).lineHeight(M.lineHeading).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
      Text(this.localized(this.step === 1 ? $r('app.string.first_run_ssh_description') : $r('app.string.first_run_model_description')))
        .width('100%').fontSize(M.typeBody).lineHeight(M.lineBody).fontColor($r('app.color.text_secondary'))
      if (this.error) FormFeedback({ message: this.error, error: true })
      Row({ space: M.spaceMd }) {
        FormAction({ actionId: 'first-run-skip-step', label: this.localized($r('app.string.first_run_skip_step')),
          quiet: true, available: !this.busy, onAction: this.onSkip })
        Blank()
        FormAction({ actionId: 'first-run-configure', label: this.actionLabel(), primary: true, busy: this.busy,
          onAction: (): void => { if (this.configured) this.onSkip(); else this.onConfigure(); } })
      }.width('100%').margin({ top: M.spaceSm })
    }.id('first-run-guide').width('100%').padding(M.spaceLg).alignItems(HorizontalAlign.Start)
      .backgroundColor($r('app.color.component_chip')).borderRadius(M.surfaceRadius)
      .border({ width: 1, color: $r('app.color.component_border') }).shadow(ShadowStyle.OUTER_DEFAULT_MD)
  }
}
