import { ComponentMetrics } from '../model/ComponentMetrics';

@Component
export struct AppBrand {
  @Prop iconSize: number = 32;
  @Prop textSize: number = 16;
  @Prop subtitle: string = '';

  build() {
    Row({ space: 10 }) {
      Image($r('app.media.agentgo_brand'))
        .width(this.iconSize).height(this.iconSize).objectFit(ImageFit.Contain)
        .borderRadius(this.iconSize * 0.24).clip(true).draggable(false).accessibilityLevel('no')
      Column({ space: 2 }) {
        Text($r('app.string.EntryAbility_label')).fontSize(this.textSize).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle) {
          Text(this.subtitle).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').alignItems(VerticalAlign.Center)
  }
}
