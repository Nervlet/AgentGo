import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { AppBrand } from '../../../shared/components/AppBrand';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { BuildVersions } from '../model/BuildVersions';

/** App information closes the settings list on its own, apart from the setting groups. */
@Component
export struct SettingsAboutRow {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @StorageProp('appAccentBackground') private accentBackground: string = '#E9EEFC';
  @Prop rowId: string = 'settings-about';
  @Prop selected: boolean = false;
  /** The sidebar uses a tighter brand than the full-width overview. */
  @Prop compact: boolean = false;
  onOpen: () => void = (): void => {};

  private label(): string {
    this.appLanguageRevision;
    return localized($r('app.string.settings_about_agentgo_119')) + ', ' + BuildVersions.appVersion;
  }

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: M.spaceSm }) {
        AppBrand({ iconSize: this.compact ? 22 : 26, textSize: this.compact ? M.typeBody : M.typeLabel }).layoutWeight(1)
        Text(BuildVersions.appVersion).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
        WorkbenchIcon({ name: 'chevron-right', iconSize: M.iconInline, color: $r('app.color.text_muted') })
      }.width('100%').padding({ left: this.compact ? 10 : 0, right: M.spaceSm })
    }.id(this.rowId).width('100%').constraintSize({ minHeight: M.settingsRowHeight }).padding(0)
      .margin({ top: M.spaceLg }).borderRadius(M.controlRadius)
      .backgroundColor(this.selected ? this.accentBackground : Color.Transparent)
      .border({ width: { top: 0.5 }, color: $r('app.color.settings_divider') })
      .accessibilityText(this.label()).onClick(this.onOpen)
  }
}
