import { localized } from '../../../shared/i18n/Localization';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ProviderIcon } from '../../../shared/components/ProviderIcon';
import { PluginIcon } from '../../../shared/components/PluginIcon';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

@Component
export struct SettingsHeader {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop title: string = '';
  @Prop provider: string = '';
  @Prop pluginId: string = '';
  @Prop description: string = '';
  @Prop backVisible: boolean = false;
  @Prop backLabel: string = '';
  @Prop actionLabel: string = '';
  @Prop actionId: string = '';
  @Prop actionEnabled: boolean = true;
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  onBack: () => void = (): void => {};
  onAction: () => void = (): void => {};
  @Builder private noAccessory() {}
  @BuilderParam accessory: () => void = this.noAccessory;
  build() {
    Column({ space: M.spaceSm }) {
      if (this.backVisible) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: M.spaceXs }) {
            WorkbenchIcon({ name: 'chevron-left', iconSize: M.iconInline, color: $r('app.color.text_secondary') })
            Text((this.backLabel || this.localized($r('app.string.settings_settings_184')))).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
          }
        }.constraintSize({ minHeight: M.touchSize, maxWidth: '100%' }).padding({ right: M.spaceMd })
          .backgroundColor(Color.Transparent).borderRadius(M.controlRadius)
          .accessibilityText(this.localized($r('app.string.settings_back_to_label'), (this.backLabel || this.localized($r('app.string.settings_settings_184'))))).enabled(this.actionEnabled).onClick(this.onBack)
      }
      Row({ space: M.spaceMd }) {
      if (this.provider || this.pluginId) {
        Row() {
          if (this.provider) ProviderIcon({ provider: this.provider, iconSize: M.spaceXl })
          else PluginIcon({ pluginId: this.pluginId, iconSize: M.spaceXl })
        }.width(M.touchSize).height(M.touchSize).flexShrink(0).justifyContent(FlexAlign.Center)
          .backgroundColor($r('app.color.component_inset')).borderRadius(M.controlRadius)
      }
      Column({ space: 5 }) {
        Text(this.title).fontSize(M.settingsTitle).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.description) Text(this.description).fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.actionLabel) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 5 }) {
            WorkbenchIcon({ name: 'plus', iconSize: M.iconInline, color: this.accent })
            Text(this.actionLabel).fontSize(M.typeBody).fontWeight(FontWeight.Medium).fontColor(this.accent)
          }
        }.id(this.actionId).constraintSize({ minHeight: 44, maxWidth: '42%' }).padding({ left: 12, right: 12, top: 8, bottom: 8 }).borderRadius(10)
          .backgroundColor(Color.Transparent).enabled(this.actionEnabled).accessibilityText(this.actionLabel).onClick(this.onAction)
      }
      this.accessory()
      }.width('100%').alignItems(VerticalAlign.Center).constraintSize({ minHeight: M.touchSize })
    }.width('100%').padding({ left: M.pageInset, right: M.pageInset,
      top: this.backVisible ? M.spaceSm : M.spaceXl, bottom: M.spaceXl }).alignItems(HorizontalAlign.Start)
  }
}
