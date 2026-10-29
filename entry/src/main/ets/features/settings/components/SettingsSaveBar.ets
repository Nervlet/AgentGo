import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { FormAction } from '../../../shared/components/FormAction';
@Component
export struct SettingsSaveBar {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop actionId: string = '';
  @Prop label: string = '';
  @Prop status: string = '';
  @Prop actionEnabled: boolean = true;
  @Prop busy: boolean = false;
  onSave: () => void = (): void => {};
  build() {
    Row({ space: ComponentMetrics.spaceMd }) {
      Text(this.status).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Row() {
        FormAction({ actionId: this.actionId, primary: true, available: this.actionEnabled, busy: this.busy,
          label: this.busy ? this.localized($r('app.string.settings_saving_613')) : (this.label || this.localized($r('app.string.settings_save_changes_223'))),
          onAction: (): void => this.onSave() })
      }.constraintSize({ maxWidth: '55%' }).flexShrink(0).justifyContent(FlexAlign.End)
    }.width('100%').padding({ top: ComponentMetrics.spaceLg, bottom: ComponentMetrics.spaceXs })
  }
}
