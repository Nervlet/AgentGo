import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { AppBrand } from '../../../shared/components/AppBrand';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { BuildVersions } from '../model/BuildVersions';

/** App information closes the settings list on its own, apart from the setting groups. */
@Component
export struct SettingsAboutRow {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @State private hovered: boolean = false;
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
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: M.spaceSm }) {
        AppBrand({ iconSize: this.compact ? M.iconAction : M.spaceXl, textSize: this.compact ? M.sessionTitle : M.typeLabel }).layoutWeight(1)
        Text(BuildVersions.appVersion).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
        if (!this.compact) WorkbenchIcon({ name: 'chevron-right', iconSize: M.iconInline, color: $r('app.color.text_muted') })
      }.width('100%').padding({ left: M.spaceMd, right: M.spaceSm })
    }.id(this.rowId).width('100%').constraintSize({ minHeight: M.touchSize }).padding(0)
      .borderRadius(M.controlRadius).hoverEffect(HoverEffect.None)
      .onHover((over: boolean): void => { this.hovered = over; })
      .backgroundColor(this.selected ? $r('app.color.settings_selected') : this.hovered ? $r('app.color.settings_hover') : Color.Transparent)
      .accessibilityText(this.label()).onClick(this.onOpen)
  }
}
