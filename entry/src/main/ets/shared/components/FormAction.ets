import { ComponentMetrics } from '../model/ComponentMetrics';
import { WorkbenchIcon } from './WorkbenchIcon';

/**
 * The app's labeled button. Variants: primary (accent fill), default (tonal), quiet (text only),
 * destructive (tonal with error text). Icon-only actions use IconButton.
 */
@Component
export struct FormAction {
  @Prop actionId: string = '';
  @Prop label: string = '';
  @Prop icon: string = '';
  @Prop primary: boolean = false;
  @Prop fullWidth: boolean = false;
  @Prop quiet: boolean = false;
  /** Keep only the tap target when a native control already paints the label. */
  @Prop labelVisible: boolean = true;
  @Prop destructive: boolean = false;
  @Prop available: boolean = true;
  @Prop busy: boolean = false;
  /** Accessible name when it should say more than the visible label. */
  @Prop accessibilityLabel: string = '';
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  onAction: () => void = (): void => {};

  private contentColor(): ResourceColor {
    if (!this.available && !this.busy) return $r('app.color.text_muted');
    if (this.primary) return this.accentContent;
    return this.destructive ? $r('app.color.error_color') : $r('app.color.text_primary');
  }
  build() {
    Button({ type: ButtonType.Normal, stateEffect: this.labelVisible }) {
      Row({ space: ComponentMetrics.spaceSm }) {
        if (this.busy) LoadingProgress().width(ComponentMetrics.iconInline).height(ComponentMetrics.iconInline).color(this.contentColor())
        else if (this.icon) WorkbenchIcon({ name: this.icon, iconSize: ComponentMetrics.iconInline, color: this.contentColor() })
        Text(this.label).fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody)
          .fontWeight(this.labelVisible ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.labelVisible ? this.contentColor() : Color.Transparent)
      }
    }.id(this.actionId).constraintSize({ minHeight: ComponentMetrics.touchSize,
      minWidth: this.fullWidth ? '100%' : ComponentMetrics.touchSize, maxWidth: '100%' })
      .padding({ left: this.quiet ? 0 : ComponentMetrics.spaceLg, right: this.quiet ? 0 : ComponentMetrics.spaceLg,
        top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
      // Tonal buttons use the chip surface: component_inset is darker than settings pages in dark theme.
      .backgroundColor(this.quiet ? Color.Transparent : this.primary && (this.available || this.busy) ? this.accent : $r('app.color.component_chip'))
      .borderRadius(ComponentMetrics.controlRadius).opacity(1).enabled(this.available && !this.busy)
      .hoverEffect(this.labelVisible ? HoverEffect.Auto : HoverEffect.None)
      .accessibilityText(this.accessibilityLabel || this.label).onClick(this.onAction)
  }
}
