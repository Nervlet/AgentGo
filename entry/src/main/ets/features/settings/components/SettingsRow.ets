import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ProviderIcon } from '../../../shared/components/ProviderIcon';
import { PluginIcon } from '../../../shared/components/PluginIcon';

/** A settings destination: one name, one supporting line, and a compact state. */
@Component
export struct SettingsRow {
  @Prop rowId: string = '';
  @Prop title: string = '';
  @Prop description: string = '';
  @Prop icon: string = '';
  @Prop provider: string = '';
  @Prop pluginId: string = '';
  @Prop status: string = '';
  @Prop tone: string = 'neutral';
  @Prop available: boolean = true;
  onOpen: () => void = (): void => {};

  build() {
    Button({ type: ButtonType.Normal }) {
      Row({ space: M.spaceLg }) {
        if (this.provider || this.pluginId || this.icon) {
          Row() {
            if (this.provider) ProviderIcon({ provider: this.provider, iconSize: M.iconAction })
            else if (this.pluginId) PluginIcon({ pluginId: this.pluginId, iconSize: M.iconAction })
            else WorkbenchIcon({ name: this.icon, iconSize: M.iconAction, color: $r('app.color.text_secondary') })
          }.width(M.spaceXl).flexShrink(0).justifyContent(FlexAlign.Center).accessibilityLevel('no')
        }
        Column({ space: M.spaceXs }) {
          Text(this.title).fontSize(M.typeLabel).lineHeight(M.lineBody).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.description) Text(this.description).fontSize(M.typeCaption).lineHeight(M.lineCaption)
            .fontColor($r('app.color.text_secondary')).width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.status) Text(this.status).fontSize(M.typeCaption).lineHeight(M.lineCaption)
          .fontColor(this.tone === 'error' || this.tone === 'warning' ? $r('app.color.warning_color') : $r('app.color.text_secondary'))
          .constraintSize({ maxWidth: '26%' }).maxLines(2).textAlign(TextAlign.End).textOverflow({ overflow: TextOverflow.Ellipsis })
        WorkbenchIcon({ name: 'chevron-right', iconSize: M.iconInline, color: $r('app.color.text_muted') })
      }.width('100%').padding({ top: M.spaceLg, bottom: M.spaceLg })
    }.id(this.rowId).width('100%').constraintSize({ minHeight: M.settingsRowHeight }).padding(0)
      .borderRadius(0).backgroundColor(Color.Transparent)
      .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
      .accessibilityText(this.title + (this.description ? ', ' + this.description : '') + (this.status ? ', ' + this.status : ''))
      .enabled(this.available).onClick(this.onOpen)
  }
}
