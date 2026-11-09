import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { FormAction } from '../../../shared/components/FormAction';
import { StatusChip } from '../../../shared/components/StatusChip';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

/** A built-in feature that turns on in place; preparation, failures and recovery stay under its switch. */
@Component
export struct FeatureSwitchRow {
  @Prop rowId: string = '';
  @Prop icon: string = '';
  @Prop title: string = '';
  /** Read by screen readers instead of the visible title when the page title already names the feature. */
  @Prop accessibleName: string = '';
  @Prop description: string = '';
  @Prop details: string = '';
  /** Only for states the switch does not already express; positive, neutral, warning or error. */
  @Prop status: string = '';
  @Prop tone: string = 'neutral';
  @Prop error: string = '';
  @Prop progress: string = '';
  @Prop switchOn: boolean = false;
  /** The saved value is not known yet: a spinner holds the switch's place instead of showing a guess. */
  @Prop pending: boolean = false;
  @Prop canToggle: boolean = false;
  @Prop actionId: string = '';
  @Prop actionLabel: string = '';
  @Prop canAct: boolean = true;
  onToggle: (value: boolean) => void = (_value: boolean): void => {};
  onAction: () => void = (): void => {};
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @Builder private noExtra() {}
  @BuilderParam extra: () => void = this.noExtra;

  build() {
    Column({ space: M.spaceSm }) {
      Row({ space: M.spaceLg }) {
        if (this.icon) {
          Row() { WorkbenchIcon({ name: this.icon, iconSize: M.iconAction, color: $r('app.color.text_secondary') }) }
            .width(M.spaceXl).flexShrink(0).justifyContent(FlexAlign.Center).accessibilityLevel('no')
        }
        Column({ space: M.spaceXs }) {
          Text(this.title).fontSize(M.typeLabel).lineHeight(M.lineBody).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).width('100%')
          if (this.description) Text(this.description).fontSize(M.typeCaption).lineHeight(M.lineCaption)
            .fontColor($r('app.color.text_secondary')).width('100%')
          if (this.status) StatusChip({ label: this.status, tone: this.tone })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.pending) {
          Row() { LoadingProgress().width(M.iconAction).height(M.iconAction).color(this.accent) }
            .width(M.touchSize).height(28).justifyContent(FlexAlign.Center)
        } else {
          Toggle({ type: ToggleType.Switch, isOn: this.switchOn }).id(this.rowId + '-switch')
            .width(M.touchSize).height(28).responseRegion({ x: 0, y: -8, width: M.touchSize, height: M.touchSize })
            .selectedColor(this.accent).enabled(this.canToggle).accessibilityText(this.accessibleName || this.title).onChange(this.onToggle)
        }
      }.width('100%').constraintSize({ minHeight: M.touchSize })
      if (this.error) Text(this.error).id(this.rowId + '-error').fontSize(M.typeCaption).lineHeight(M.lineCaption)
        .fontColor($r('app.color.warning_color')).width('100%')
      if (this.progress) Text(this.progress).fontSize(M.typeCaption).lineHeight(M.lineCaption)
        .fontColor($r('app.color.text_secondary')).width('100%')
      if (this.actionLabel) FormAction({ actionId: this.actionId, label: this.actionLabel, quiet: true,
        available: this.canAct, onAction: this.onAction })
      this.extra()
      if (this.details) Text(this.details).fontSize(M.typeCaption).lineHeight(M.lineCaption)
        .fontColor($r('app.color.text_muted')).width('100%')
    }.id(this.rowId).width('100%').constraintSize({ minHeight: M.settingsRowHeight })
      .padding({ top: M.spaceLg, bottom: M.spaceLg }).alignItems(HorizontalAlign.Start)
      .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
  }
}
