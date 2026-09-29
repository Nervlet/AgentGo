import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { PluginIcon } from '../../../shared/components/PluginIcon';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { StatusBadge } from '../../../shared/components/StatusBadge';

/** Shared presentation only. Each caller owns its switch scope, persistence and navigation. */
@Component
export struct BuiltinPluginCard {
  @Prop pluginId: string = '';
  @Prop cardId: string = '';
  @Prop title: string = '';
  @Prop scope: string = '';
  @Prop description: string = '';
  @Prop status: string = '';
  @Prop tone: string = 'neutral';
  @Prop error: string = '';
  @Prop footnote: string = '';
  @Prop showSwitch: boolean = false;
  @Prop switchOn: boolean = false;
  @Prop canToggle: boolean = false;
  @Prop toggleId: string = '';
  @Prop toggleLabel: string = '';
  @Prop actionId: string = '';
  @Prop actionLabel: string = '';
  @Prop actionDescription: string = '';
  @Prop canAct: boolean = true;
  onToggle: (value: boolean) => void = (_value: boolean): void => {};
  onAction: () => void = (): void => {};
  @StorageProp('appAccentColor') private accent: string = '#355ADB';

  build() {
    Column({ space: ComponentMetrics.spaceMd }) {
      Row({ space: ComponentMetrics.spaceSm }) {
        Row() { PluginIcon({ pluginId: this.pluginId, iconSize: ComponentMetrics.iconAction }) }
          .width(ComponentMetrics.iconAction + ComponentMetrics.spaceSm * 2)
          .height(ComponentMetrics.iconAction + ComponentMetrics.spaceSm * 2).flexShrink(0)
          .justifyContent(FlexAlign.Center).borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor($r('app.color.component_inset')).accessibilityLevel('no')
        Column({ space: ComponentMetrics.spaceXs }) {
          Text(this.title).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).width('100%')
          Text(this.scope).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
            .fontColor($r('app.color.text_secondary')).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.showSwitch) {
          Toggle({ type: ToggleType.Switch, isOn: this.switchOn }).id(this.toggleId)
            .width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize - ComponentMetrics.spaceSm * 2)
            .responseRegion({ x: 0, y: -ComponentMetrics.spaceSm, width: ComponentMetrics.touchSize, height: ComponentMetrics.touchSize })
            .selectedColor(this.accent).enabled(this.canToggle).accessibilityText(this.toggleLabel)
            .onChange((value: boolean): void => this.onToggle(value))
        }
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      Text(this.description).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
        .fontColor($r('app.color.text_secondary')).width('100%')
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Center }) {
        Row() { StatusBadge({ label: this.status, tone: this.tone }) }
          .constraintSize({ minHeight: ComponentMetrics.touchSize, maxWidth: '100%' })
        if (this.actionLabel) {
          Button({ type: ButtonType.Normal }) {
            Row({ space: ComponentMetrics.spaceXs }) {
              Text(this.actionLabel).fontSize(ComponentMetrics.typeCaption)
                .fontColor(this.canAct ? this.accent : $r('app.color.text_secondary')).flexShrink(1)
              WorkbenchIcon({ name: 'chevron-right', iconSize: ComponentMetrics.iconInline,
                color: this.canAct ? this.accent : $r('app.color.text_secondary') })
            }.constraintSize({ maxWidth: '100%' })
          }.id(this.actionId).constraintSize({ minHeight: ComponentMetrics.touchSize, maxWidth: '100%' })
            .padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm }).borderRadius(ComponentMetrics.controlRadius)
            .backgroundColor(Color.Transparent).enabled(this.canAct)
            .accessibilityText(this.actionDescription || this.actionLabel).onClick(() => this.onAction())
        } else if (this.footnote) {
          Text(this.footnote).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
            .fontColor($r('app.color.text_secondary')).constraintSize({ maxWidth: '100%' })
        }
      }.width('100%')
      if (this.error) Text(this.error).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
        .fontColor($r('app.color.error_color')).width('100%')
    }.id(this.cardId).width('100%').padding(ComponentMetrics.surfaceInset).alignItems(HorizontalAlign.Start)
      .borderRadius(ComponentMetrics.surfaceRadius).backgroundColor($r('app.color.component_surface'))
      .border({ width: 0.5, color: $r('app.color.component_border') })
  }
}
