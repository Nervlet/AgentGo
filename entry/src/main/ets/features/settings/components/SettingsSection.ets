import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

@Component
export struct SettingsSection {
  @Prop title: string = '';
  @Prop description: string = '';
  @Prop icon: string = '';
  @Prop grouped: boolean = false;
  @BuilderParam body: () => void;

  build() {
    Column({ space: M.spaceMd }) {
      if (this.title) {
        Row({ space: M.spaceSm }) {
          if (this.icon) WorkbenchIcon({ name: this.icon, iconSize: M.iconInline, color: $r('app.color.text_secondary') })
          Column({ space: M.spaceXs }) {
            Text(this.title).fontSize(M.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            if (this.description) Text(this.description).fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%')
      }
      if (this.grouped) {
        Column() { this.body() }.width('100%').padding({ left: M.spaceLg, right: M.spaceLg })
          .alignItems(HorizontalAlign.Start).backgroundColor($r('app.color.settings_group'))
          .borderRadius(M.surfaceRadius).border({ width: 0.5, color: $r('app.color.settings_divider') })
      } else {
        this.body()
      }
    }.width('100%').padding({ bottom: M.spaceXl }).alignItems(HorizontalAlign.Start)
  }
}
