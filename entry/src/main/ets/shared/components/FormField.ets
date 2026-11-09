import { localized } from '../i18n/Localization';
import { ComponentMetrics } from '../model/ComponentMetrics';
import { WorkbenchIcon } from './WorkbenchIcon';

/** One input surface owns both the editable text and its trailing action. */
@Component
export struct FormField {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop fieldId: string = '';
  @Prop @Watch('resetVisibility') identity: string = '';
  @Prop label: string = '';
  @Prop @Watch('valueChanged') value: string = '';
  @Prop placeholder: string = '';
  @Prop helper: string = '';
  @Prop error: string = '';
  @Prop secret: boolean = false;
  @Prop editable: boolean = true;
  @Prop horizontal: boolean = false;
  @Prop limit: number = 2048;
  /** Several lines, e.g. one command argument per line. Not combined with `secret`. */
  @Prop multiline: boolean = false;
  @State private revealed: boolean = false;
  @State private focused: boolean = false;
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('workbenchForeground') @Watch('resetVisibility') private foreground: boolean = true;
  onChange: (value: string) => void = (_value: string): void => {};

  private resetVisibility(): void { this.revealed = false; }
  private valueChanged(): void { if (!this.value) this.revealed = false; }

  build() {
    Flex({ direction: this.horizontal ? FlexDirection.Row : FlexDirection.Column, alignItems: ItemAlign.Start }) {
      Text(this.label).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width(this.horizontal ? '24%' : '100%')
        .padding({ top: this.horizontal ? ComponentMetrics.spaceMd : 0, right: ComponentMetrics.spaceMd,
          bottom: this.horizontal ? 0 : ComponentMetrics.spaceSm })
      Column({ space: ComponentMetrics.spaceSm }) {
      Row() {
        if (this.multiline) {
          TextArea({ text: this.value, placeholder: this.placeholder })
            .id(this.fieldId).layoutWeight(1).constraintSize({ minHeight: 96 })
            .maxLength(this.limit).fontSize(ComponentMetrics.typeBody)
            .backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius)
            .fontColor(this.editable ? $r('app.color.text_primary') : $r('app.color.text_muted'))
            .placeholderColor($r('app.color.text_muted')).enabled(this.editable)
            .accessibilityText(this.label).onChange(this.onChange)
            .onFocus(() => { this.focused = true; }).onBlur(() => { this.focused = false; })
        } else {
        TextInput({ text: this.value, placeholder: this.placeholder })
          .id(this.fieldId).layoutWeight(1).height(ComponentMetrics.touchSize)
          .type(this.secret ? InputType.Password : InputType.Normal)
          .showPasswordIcon(false).showPassword(this.revealed)
          .onSecurityStateChange((visible: boolean): void => { this.revealed = visible; })
          .maxLength(this.limit).fontSize(ComponentMetrics.typeBody)
          .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd })
          .backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius)
          .fontColor(this.editable ? $r('app.color.text_primary') : $r('app.color.text_muted'))
          .placeholderColor($r('app.color.text_muted')).enabled(this.editable)
          .accessibilityText(this.label).onChange(this.onChange)
          .onFocus(() => { this.focused = true; }).onBlur(() => { this.focused = false; })
        }
        if (this.secret) {
          Button({ type: ButtonType.Normal }) {
            WorkbenchIcon({ name: this.revealed ? 'eye-off' : 'eye', iconSize: ComponentMetrics.iconAction })
          }.id(this.fieldId + '-visibility').width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize)
            .padding(0).backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius)
            .accessibilityText(this.revealed ? this.localized($r('app.string.app_hide_field'), this.label) : this.localized($r('app.string.app_show_field'), this.label))
            .enabled(this.editable).onClick(() => { this.revealed = !this.revealed; })
        }
      }.width('100%').padding(1).borderRadius(ComponentMetrics.controlRadius)
        .backgroundColor($r('app.color.component_inset'))
        .border({ width: 1, color: this.error ? $r('app.color.error_color') : this.focused ? this.accent : $r('app.color.component_border') })
      if (this.error || this.helper) {
        Text(this.error || this.helper).id(this.fieldId + '-hint').width('100%')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
          .fontColor(this.error ? $r('app.color.error_color') : $r('app.color.text_secondary'))
      }
      }.width(this.horizontal ? '76%' : '100%').alignItems(HorizontalAlign.Start)
    }.width('100%')
  }
}
