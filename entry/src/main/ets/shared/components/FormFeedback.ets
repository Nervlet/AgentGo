import { ComponentMetrics } from '../model/ComponentMetrics';
import { WorkbenchIcon } from './WorkbenchIcon';

@Component
export struct FormFeedback {
  @Prop message: string = '';
  @Prop error: boolean = false;
  @Prop neutral: boolean = false;
  build() {
    Row({ space: ComponentMetrics.spaceSm }) {
      if (this.error || !this.neutral) {
        WorkbenchIcon({ name: this.error ? 'alert' : 'check', iconSize: ComponentMetrics.iconInline,
          color: this.error ? $r('app.color.error_color') : $r('app.color.success_color') })
      }
      Text(this.message).layoutWeight(1).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
        .fontColor(this.error ? $r('app.color.error_color') : this.neutral ? $r('app.color.text_secondary') : $r('app.color.success_color'))
    }.width('100%').alignItems(VerticalAlign.Top)
  }
}
