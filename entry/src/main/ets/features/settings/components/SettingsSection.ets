import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
@Component
export struct SettingsSection {
  @Prop title: string = '';
  @Prop description: string = '';
  @BuilderParam body: () => void;
  build() {
    Column({ space: 12 }) {
      if (this.title) {
        Column({ space: 4 }) {
          Text(this.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          if (this.description) Text(this.description).fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary'))
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      this.body()
    }.width('100%').padding(14).borderRadius(ComponentMetrics.surfaceRadius)
      .border({ width: 0.5, radius: ComponentMetrics.surfaceRadius, color: $r('app.color.component_border') })
      .backgroundColor($r('app.color.component_surface'))
      .alignItems(HorizontalAlign.Start)
  }
}
