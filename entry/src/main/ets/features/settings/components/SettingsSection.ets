import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
@Component
export struct SettingsSection {
  @Prop title: string = '';
  @Prop description: string = '';
  @BuilderParam body: () => void;
  build() {
    Column({ space: ComponentMetrics.spaceLg }) {
      if (this.title) {
        Column({ space: ComponentMetrics.spaceXs }) {
          Text(this.title).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
          if (this.description) Text(this.description).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        }.width('100%').padding({ bottom: ComponentMetrics.spaceMd }).alignItems(HorizontalAlign.Start)
          .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
      }
      this.body()
    }.width('100%').padding({ bottom: ComponentMetrics.spaceLg }).alignItems(HorizontalAlign.Start)
  }
}
