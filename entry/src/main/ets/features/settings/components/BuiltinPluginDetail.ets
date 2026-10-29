import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { FormAction } from '../../../shared/components/FormAction';
import { StatusChip } from '../../../shared/components/StatusChip';
import { SettingsSection } from './SettingsSection';

/** Configuration and failure recovery live in the destination, away from the catalog. */
@Component
export struct BuiltinPluginDetail {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop detailId: string = '';
  @Prop title: string = '';
  @Prop description: string = '';
  @Prop details: string = '';
  @Prop status: string = '';
  /** positive, neutral, warning or error; shows the status as a chip under the switch. */
  @Prop tone: string = '';
  @Prop error: string = '';
  @Prop progress: string = '';
  @Prop showSwitch: boolean = false;
  @Prop switchOn: boolean = false;
  @Prop canToggle: boolean = false;
  @Prop toggleId: string = '';
  @Prop toggleLabel: string = '';
  @Prop actionId: string = '';
  @Prop actionLabel: string = '';
  @Prop canAct: boolean = true;
  onToggle: (value: boolean) => void = (_value: boolean): void => {};
  onAction: () => void = (): void => {};
  @StorageProp('appAccentColor') private accent: string = '#355ADB';

  @Builder private stateContent() {
    Row({ space: M.spaceMd }) {
      Column({ space: M.spaceXs }) {
        Text(this.showSwitch ? this.localized($r('app.string.settings_enable_plugin_named'), this.title) : this.status).fontSize(M.typeLabel).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).width('100%')
        if (this.showSwitch && this.status && this.tone) StatusChip({ label: this.status, tone: this.tone })
        else if (this.showSwitch) Text(this.status).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.showSwitch) Toggle({ type: ToggleType.Switch, isOn: this.switchOn }).id(this.toggleId)
        .width(M.touchSize).height(28).responseRegion({ x: 0, y: -8, width: M.touchSize, height: M.touchSize })
        .selectedColor(this.accent).enabled(this.canToggle).accessibilityText(this.toggleLabel).onChange(this.onToggle)
    }.width('100%').constraintSize({ minHeight: M.touchSize })
    if (this.error) Text(this.error).id(this.detailId + '-error').fontSize(M.typeBody).lineHeight(M.lineBody)
      .fontColor($r('app.color.warning_color')).width('100%')
    if (this.progress) Text(this.progress).fontSize(M.typeCaption).lineHeight(M.lineCaption)
      .fontColor($r('app.color.text_secondary')).width('100%')
    if (this.actionLabel) FormAction({ actionId: this.actionId, label: this.actionLabel,
      primary: !this.error, quiet: !!this.error, available: this.canAct, onAction: this.onAction })
  }

  @Builder private information() {
    Text(this.description).fontSize(M.typeBody).lineHeight(M.lineBody).fontColor($r('app.color.text_primary')).width('100%')
    if (this.details) Text(this.details).fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
  }

  build() {
    Column({ space: M.spaceXl }) {
      SettingsSection({ title: this.localized($r('app.string.settings_status_228')), body: () => { this.stateContent(); } })
      SettingsSection({ title: this.localized($r('app.string.settings_plugin_information_229')), body: () => { this.information(); } })
    }.id(this.detailId).width('100%').alignItems(HorizontalAlign.Start)
  }
}
