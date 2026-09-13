import { WorkbenchIcon } from './WorkbenchIcon';

/** Shared visual content; the owning Button keeps its behavior, state and 44 vp touch target. */
@Component
export struct ActionLabel {
  @Prop label: string = '';
  @Prop icon: string = '';
  @Prop color: ResourceColor = $r('app.color.text_primary');
  @Prop textSize: number = 13;
  @Prop iconSize: number = 16;

  build() {
    Row({ space: 5 }) {
      if (this.icon) WorkbenchIcon({ name: this.icon, iconSize: this.iconSize, color: this.color })
      Text(this.label).fontSize(this.textSize).fontColor(this.color)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
    }.constraintSize({ maxWidth: '100%' }).justifyContent(FlexAlign.Center)
  }
}
