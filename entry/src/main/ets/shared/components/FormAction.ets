import { ComponentMetrics } from '../model/ComponentMetrics';
import { WorkbenchIcon } from './WorkbenchIcon';

/**
 * The app's labeled button. Variants: primary (accent fill), default (tonal), quiet (text only),
 * destructive (tonal with error text), keycap (compact keyboard shortcut). Icon-only actions use IconButton.
 */
@Component
export struct FormAction {
  @Prop actionId: string = '';
  @Prop label: string = '';
  @Prop icon: string = '';
  @Prop primary: boolean = false;
  @Prop fullWidth: boolean = false;
  @Prop quiet: boolean = false;
  @Prop keycap: boolean = false;
  @Prop destructive: boolean = false;
  @Prop available: boolean = true;
  @Prop busy: boolean = false;
  /** Accessible name when it should say more than the visible label. */
  @Prop accessibilityLabel: string = '';
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  @State private keycapHovered: boolean = false;
  onAction: () => void = (): void => {};

  private contentColor(): ResourceColor {
    if (!this.available && !this.busy) return $r('app.color.text_muted');
    if (this.primary) return this.accentContent;
    return this.destructive ? $r('app.color.error_color') : $r('app.color.text_primary');
  }
  @Builder private keycapLabel() {
    Text(this.label).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
      .fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
      .padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
      .border({ width: 1, color: $r('app.color.component_border'), radius: ComponentMetrics.chipRadius })
      .backgroundColor(this.keycapHovered ? $r('app.color.component_highlight') : $r('app.color.component_chip'))
  }
  build() {
    Button({ type: ButtonType.Normal, stateEffect: !this.keycap }) {
      if (this.keycap) {
        this.keycapLabel()
      } else {
        Row({ space: ComponentMetrics.spaceSm }) {
          if (this.busy) LoadingProgress().width(ComponentMetrics.iconInline).height(ComponentMetrics.iconInline).color(this.contentColor())
          else if (this.icon) WorkbenchIcon({ name: this.icon, iconSize: ComponentMetrics.iconInline, color: this.contentColor() })
          Text(this.label).fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody)
            .fontWeight(FontWeight.Medium).fontColor(this.contentColor())
        }
      }
    }.id(this.actionId).constraintSize({ minHeight: ComponentMetrics.touchSize,
      minWidth: this.fullWidth ? '100%' : ComponentMetrics.touchSize, maxWidth: '100%' })
      .padding({ left: this.quiet || this.keycap ? 0 : ComponentMetrics.spaceLg, right: this.quiet || this.keycap ? 0 : ComponentMetrics.spaceLg,
        top: this.keycap ? 0 : ComponentMetrics.spaceSm, bottom: this.keycap ? 0 : ComponentMetrics.spaceSm })
      // Tonal buttons use the chip surface: component_inset is darker than settings pages in dark theme.
      .backgroundColor(this.quiet || this.keycap ? Color.Transparent :
        this.primary && (this.available || this.busy) ? this.accent : $r('app.color.component_chip'))
      .borderRadius(ComponentMetrics.controlRadius).opacity(1).enabled(this.available && !this.busy)
      .hoverEffect(this.keycap ? HoverEffect.None : HoverEffect.Auto)
      .onHover((hovered: boolean): void => { if (this.keycap) this.keycapHovered = hovered; })
      .accessibilityText(this.accessibilityLabel || this.label).onClick(this.onAction)
  }
}
