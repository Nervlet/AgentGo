import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ProviderIcon } from '../../../shared/components/ProviderIcon';
import { PluginIcon } from '../../../shared/components/PluginIcon';

@Component
export struct SettingsHeader {
  @Prop title: string = '';
  @Prop provider: string = '';
  @Prop pluginId: string = '';
  @Prop description: string = '';
  @Prop backVisible: boolean = false;
  @Prop actionLabel: string = '';
  @Prop actionId: string = '';
  @Prop actionEnabled: boolean = true;
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  onBack: () => void = (): void => {};
  onAction: () => void = (): void => {};
  build() {
    Row({ space: 8 }) {
      if (this.backVisible) {
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
          .width(44).height(44).padding(0).backgroundColor(Color.Transparent).borderRadius(10)
          .accessibilityText('返回').enabled(this.actionEnabled).onClick(this.onBack)
      }
      if (this.provider) ProviderIcon({ provider: this.provider, iconSize: 24 })
      else if (this.pluginId) PluginIcon({ pluginId: this.pluginId })
      Column({ space: 5 }) {
        Text(this.title).fontSize(19).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.description) Text(this.description).fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.actionLabel) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 5 }) {
            WorkbenchIcon({ name: 'plus', iconSize: 16, color: this.accentContent })
            Text(this.actionLabel).fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.accentContent)
          }
        }.id(this.actionId).height(44).padding({ left: 12, right: 12 }).borderRadius(10)
          .backgroundColor(this.accent).enabled(this.actionEnabled).accessibilityText(this.actionLabel).onClick(this.onAction)
      }
    }.width('100%').padding({ left: this.backVisible ? 8 : 20, right: 20, top: 16, bottom: 16 })
      .alignItems(VerticalAlign.Center)
  }
}
