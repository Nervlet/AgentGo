import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

/** A controlled device picker shared by settings headers. Pages own their selection and drafts. */
@Component
export struct SettingsDevicePicker {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop pickerId: string = '';
  @Prop options: SelectOption[] = [];
  @Prop selectedIndex: number = 0;
  @Prop value: string = '';
  @Prop viewportWidth: number = 400;
  @Prop available: boolean = true;
  onSelect: (index: number) => void = (_index: number): void => {};

  build() {
    Select(this.options).id(this.pickerId).selected(this.selectedIndex).value((this.value || this.localized($r('app.string.settings_this_device_187'))))
      .constraintSize({ maxWidth: Math.min(M.settingsDevicePickerMaxWidth,
        Math.max(M.touchSize * 2, (this.viewportWidth - M.pageInset * 2) * 0.42)) })
      .height(M.touchSize).font({ size: M.typeCaption }).fontColor($r('app.color.text_primary'))
      .borderRadius(M.controlRadius).backgroundColor(Color.Transparent)
      .enabled(this.available).accessibilityText(this.localized($r('app.string.settings_configure_device_named'), (this.value || this.localized($r('app.string.settings_this_device_187'))))).onSelect(this.onSelect)
  }
}
