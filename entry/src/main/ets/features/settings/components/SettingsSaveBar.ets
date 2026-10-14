import { localized } from '../../../shared/i18n/Localization';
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
    Row({ space: 12 }) {
      Text(this.status).fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Button(this.busy ? this.localized($r('app.string.settings_saving_613')) : (this.label || this.localized($r('app.string.settings_save_changes_223'))), { type: ButtonType.Normal }).id(this.actionId)
        .constraintSize({ minHeight: 44, maxWidth: '55%' }).padding({ left: 18, right: 18, top: 8, bottom: 8 }).borderRadius(10).fontSize(13).fontWeight(FontWeight.Medium)
        .backgroundColor(this.accent).fontColor(this.accentContent).enabled(this.actionEnabled && !this.busy).onClick(this.onSave)
    }.width('100%').padding({ top: 20, bottom: 4 })
  }
}
