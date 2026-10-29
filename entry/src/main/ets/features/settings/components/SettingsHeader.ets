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
  private backText(): string { return this.backLabel || this.localized($r('app.string.settings_settings_184')); }
  // Pages below a category (editors, detail pages) get a smaller title than category roots.
  private nested(): boolean {
    return this.backVisible && this.backLabel !== '' && this.backLabel !== this.localized($r('app.string.settings_settings_184')) &&
      this.backLabel !== this.localized($r('app.string.settings_workspace_611'));
  }
  build() {
    Row({ space: M.spaceMd }) {
      if (this.backVisible) {
        Button({ type: ButtonType.Normal }) {
          WorkbenchIcon({ name: 'chevron-left', iconSize: M.iconAction, color: $r('app.color.text_secondary') })
        }.width(M.touchSize).height(M.touchSize).flexShrink(0).padding(0)
          .backgroundColor(Color.Transparent).borderRadius(M.controlRadius)
          .accessibilityText(this.localized($r('app.string.settings_back_to_label'), this.backText())).enabled(this.actionEnabled).onClick(this.onBack)
      }
      if (this.provider || this.pluginId) {
        Row() {
          if (this.provider) ProviderIcon({ provider: this.provider, iconSize: M.spaceXl })
          else PluginIcon({ pluginId: this.pluginId, iconSize: M.spaceXl })
        }.width(M.touchSize).height(M.touchSize).flexShrink(0).justifyContent(FlexAlign.Center)
          .backgroundColor($r('app.color.component_inset')).borderRadius(M.controlRadius)
      }
      Column({ space: M.spaceXs }) {
        Text(this.title).fontSize(this.nested() ? M.settingsNestedTitle : M.settingsPageTitle).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.description) Text(this.description).fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.actionLabel) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 5 }) {
            WorkbenchIcon({ name: 'plus', iconSize: M.iconInline, color: this.accent })
            Text(this.actionLabel).fontSize(M.typeBody).fontWeight(FontWeight.Medium).fontColor(this.accent)
          }
        }.id(this.actionId).constraintSize({ minHeight: M.touchSize, maxWidth: '42%' }).padding({ left: M.spaceMd, right: M.spaceMd, top: M.spaceSm, bottom: M.spaceSm }).borderRadius(10)
          .backgroundColor(Color.Transparent).enabled(this.actionEnabled).accessibilityText(this.actionLabel).onClick(this.onAction)
      }
      this.accessory()
    }.width('100%').alignItems(VerticalAlign.Center).constraintSize({ minHeight: M.touchSize })
    // A visible back button sits in the leading inset so its glyph lines up with the page content.
    .padding({ left: this.backVisible ? M.spaceSm : M.pageInset, right: M.pageInset,
      top: this.backVisible ? M.spaceSm : M.spaceXl, bottom: M.spaceLg })
  }
}
