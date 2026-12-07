import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

@Component
export struct ComposerPrimaryAction {
  @Prop buttonId: string = '';
  @Prop label: string = '';
  @Prop icon: 'send' | 'play' | 'stop' = 'send';
  @Prop available: boolean = false;
  onAction: () => void = () => {};
  onLongPress: () => void = () => {};

  build() {
    if (this.icon === 'stop') {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Rect().width(12).height(12).radius(3).fill(Color.Transparent).stroke($r('app.color.text_secondary')).strokeWidth(1.5)
      }.id(this.buttonId).width(M.touchSize).height(M.touchSize).padding(0).borderRadius(M.controlRadius)
        .backgroundColor(Color.Transparent).enabled(this.available).accessibilityText(this.label).onClick(this.onAction)
    } else {
      Row({ space: 0 }) {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row() {
            WorkbenchIcon({ name: this.icon, iconSize: 17,
              color: this.available ? $r('app.color.text_primary') : $r('app.color.text_muted') })
          }.justifyContent(FlexAlign.Center).height(M.composerPrimarySize).width(M.composerPrimarySize).borderRadius(M.composerPrimarySize / 2)
            .backgroundColor(this.available ? $r('app.color.component_chip') : $r('app.color.component_inset'))
            .border({ width: 0.5, color: $r('app.color.component_border') })
        }.id(this.buttonId).width(M.touchSize).height(M.touchSize).padding(0)
          .backgroundColor(Color.Transparent).enabled(this.available).accessibilityText(this.label).onClick(this.onAction)
          .gesture(LongPressGesture({ repeat: false }).onAction(this.onLongPress))
      }.width(M.touchSize).height(M.touchSize).backgroundColor(Color.Transparent)
    }
  }
}
