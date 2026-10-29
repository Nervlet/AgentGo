import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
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
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  build() {
    Row({ space: ComponentMetrics.spaceMd }) {
      Text(this.status).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Button(this.busy ? this.localized($r('app.string.settings_saving_613')) : (this.label || this.localized($r('app.string.settings_save_changes_223'))), { type: ButtonType.Normal }).id(this.actionId)
        .constraintSize({ minHeight: ComponentMetrics.touchSize, maxWidth: '55%' })
        .padding({ left: ComponentMetrics.spaceLg, right: ComponentMetrics.spaceLg, top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
        .borderRadius(ComponentMetrics.controlRadius).fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium)
        .backgroundColor(this.actionEnabled || this.busy ? this.accent : $r('app.color.component_inset'))
        .fontColor(this.actionEnabled || this.busy ? this.accentContent : $r('app.color.text_secondary'))
        .opacity(1).enabled(this.actionEnabled && !this.busy).onClick(this.onSave)
    }.width('100%').padding({ top: ComponentMetrics.spaceLg, bottom: ComponentMetrics.spaceXs })
  }
}
