import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

/** A controlled device picker shared by settings headers. Pages own their selection and drafts. */
@Component
export struct SettingsDevicePicker {
  @Prop pickerId: string = '';
  @Prop options: SelectOption[] = [];
  @Prop selectedIndex: number = 0;
  @Prop value: string = '本机';
  @Prop viewportWidth: number = 400;
  @Prop available: boolean = true;
  onSelect: (index: number) => void = (_index: number): void => {};

  build() {
    Select(this.options).id(this.pickerId).selected(this.selectedIndex).value(this.value)
      .constraintSize({ maxWidth: Math.min(M.settingsDevicePickerMaxWidth,
        Math.max(M.touchSize * 2, (this.viewportWidth - M.pageInset * 2) * 0.42)) })
      .height(M.touchSize).font({ size: M.typeCaption }).fontColor($r('app.color.text_primary'))
      .borderRadius(M.controlRadius).backgroundColor(Color.Transparent)
      .enabled(this.available).accessibilityText('配置设备，' + this.value).onSelect(this.onSelect)
  }
}
