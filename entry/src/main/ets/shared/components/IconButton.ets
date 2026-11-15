import { ComponentMetrics } from '../model/ComponentMetrics';
import { WorkbenchIcon } from './WorkbenchIcon';

/** Icon-only action with a 44 vp touch target; `label` is the required accessible name. */
@Component
export struct IconButton {
  @Prop icon: string = '';
  @Prop label: string = '';
  @Prop buttonId: string = '';
  @Prop iconSize: number = ComponentMetrics.iconAction;
  @Prop color: ResourceColor = $r('app.color.text_secondary');
  @Prop filled: boolean = false;
  @Prop selected: boolean = false;
  @Prop available: boolean = true;
  @Prop subtleHover: boolean = false;
  @State private hovered: boolean = false;
  onAction: () => void = (): void => {};

  build() {
    Button({ type: ButtonType.Normal }) {
      WorkbenchIcon({ name: this.icon, iconSize: this.iconSize, color: this.available ? this.color : $r('app.color.text_muted') })
    }.id(this.buttonId).width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).padding(0).flexShrink(0)
      .borderRadius(ComponentMetrics.controlRadius)
      .backgroundColor(this.selected ? $r('app.color.component_highlight') :
        this.filled || (this.subtleHover && this.hovered) ? $r('app.color.component_chip') : Color.Transparent)
      .hoverEffect(this.subtleHover ? HoverEffect.None : HoverEffect.Highlight).enabled(this.available)
      .onHover((hovered: boolean): void => { if (this.subtleHover) this.hovered = hovered; })
      .accessibilityText(this.label).onClick(() => this.onAction())
  }
}
