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
  // Adjacent buttons in the same row, indexed from zero. Each keeps its own 44 vp target.
  @Prop groupSize: number = 0;
  @Prop groupIndex: number = 0;
  @State private hovered: boolean = false;
  onShiftAction?: () => void;
  onAction: () => void = (): void => {};

  private faceSize(): number {
    return this.groupSize > 0 ? ComponentMetrics.groupedActionSize : ComponentMetrics.workbenchActionSize;
  }

  private faceOffset(): number {
    if (this.groupSize < 2 || this.groupIndex < 0 || this.groupIndex >= this.groupSize) return 0;
    // Pairs and trios share the same pitch. Never move the hover face outside the touch target.
    const gaps = this.groupSize - 1;
    const step = Math.min(ComponentMetrics.spaceSm, (ComponentMetrics.touchSize - this.faceSize()) / gaps);
    return (gaps / 2 - this.groupIndex) * step;
  }

  private glyphColor(): ResourceColor {
    if (!this.available) return $r('app.color.text_muted');
    if (this.groupSize > 0 && (this.selected || this.hovered)) return $r('app.color.text_primary');
    return this.color;
  }

  @Builder private glyph() {
    WorkbenchIcon({ name: this.icon, iconSize: this.iconSize, color: this.glyphColor(),
      strokeWidth: this.groupSize > 0 ? ComponentMetrics.groupedIconStroke : ComponentMetrics.iconStroke })
  }

  private buttonFill(): ResourceColor {
    if (this.groupSize > 0 && (this.selected || this.hovered)) return $r('app.color.workbench_tab');
    if (this.selected) return this.subtleHover ? $r('app.color.workbench_tab') : $r('app.color.component_highlight');
    if (this.filled || (this.subtleHover && this.hovered)) return $r('app.color.component_chip');
    return Color.Transparent;
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: !this.subtleHover }) {
      if (this.subtleHover) {
        Stack() { this.glyph() }.width(this.faceSize()).height(this.faceSize())
          .borderRadius(this.groupSize > 0 ? ComponentMetrics.chipRadius : ComponentMetrics.controlRadius)
          .backgroundColor(this.buttonFill()).translate({ x: this.faceOffset() })
      } else {
        this.glyph()
      }
    }.id(this.buttonId).width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).padding(0).flexShrink(0)
      .borderRadius(ComponentMetrics.controlRadius).backgroundColor(this.subtleHover ? Color.Transparent : this.buttonFill())
      .hoverEffect(this.subtleHover ? HoverEffect.None : HoverEffect.Highlight).enabled(this.available)
      .onHover((hovered: boolean): void => { if (this.subtleHover) this.hovered = hovered; })
      .accessibilityText(this.label).onClick((event: ClickEvent) => {
        if (this.onShiftAction && event.getModifierKeyState?.(['Shift'])) this.onShiftAction();
        else this.onAction();
      })
  }
}
