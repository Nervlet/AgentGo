import { localized } from '../../../shared/i18n/Localization';
import { PortForwardDraft, PortForwardDraftPatch } from '../model/PortForwardPanelState';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

@Component
struct PortForwardField {
  @Prop fieldId: string = '';
  @Prop label: string = '';
  @Prop value: string = '';
  @Prop placeholder: string = '';
  @Prop numeric: boolean = false;
  @Prop error: string = '';
  onChange: (value: string) => void = (_value: string): void => {};
  build() {
    Column({ space: M.spaceXs }) {
      Text(this.label).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
      TextInput({ text: this.value, placeholder: this.placeholder }).id(this.fieldId)
        .type(this.numeric ? InputType.Number : InputType.Normal).height(M.touchSize)
        .fontSize(M.typeBody).borderRadius(M.controlRadius).backgroundColor($r('app.color.component_inset'))
        .fontColor($r('app.color.text_primary')).onChange(this.onChange).accessibilityText(this.label)
      if (this.error) Text(this.error).fontSize(M.typeCaption).fontColor($r('app.color.error_color'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

/** Reactive component props keep direction, advanced fields and validation in sync with the retained draft. */
@Component
export struct PortForwardEditor {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop draft: PortForwardDraft;
  @Prop dirty: boolean = false;
  @Prop editable: boolean = true;
  @Prop error: string = '';
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  onChange: (patch: PortForwardDraftPatch) => void = (_patch: PortForwardDraftPatch): void => {};
  onSave: () => void = (): void => {};
  private portError(value: string, optional: boolean = false): string {
    if (optional && !value.trim()) return '';
    return /^\d+$/.test(value.trim()) && Number(value) >= 1 && Number(value) <= 65535 ? '' : this.localized($r('app.string.workspace_enter_a_whole_number_from_1_to_65535'));
  }
  build() {
    Column({ space: M.spaceMd }) {
      Text($r('app.string.workspace_direction')).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
      Select([{ value: this.localized($r('app.string.workspace_local_access_remote_from_phone')) }, { value: this.localized($r('app.string.workspace_remote_access_phone_from_remote')) }])
        .id('ports-direction').selected(this.draft.direction === 'local' ? 0 : 1)
        .value(this.draft.direction === 'local' ? this.localized($r('app.string.workspace_local_access_remote_from_phone')) : this.localized($r('app.string.workspace_remote_access_phone_from_remote')))
        .width('100%').height(M.touchSize).font({ size: M.typeBody }).fontColor($r('app.color.text_primary'))
        .backgroundColor($r('app.color.component_inset')).borderRadius(M.controlRadius)
        .onSelect((index: number): void => this.onChange({ direction: index === 0 ? 'local' : 'remote' }))
      PortForwardField({ fieldId: 'ports-target-port', label: this.draft.direction === 'local' ? this.localized($r('app.string.workspace_remote_target_port')) : this.localized($r('app.string.workspace_phone_target_port')),
        value: this.draft.targetPort, placeholder: this.localized($r('app.string.workspace_e_g_3000')), numeric: true, error: this.error ? this.portError(this.draft.targetPort) : '',
        onChange: (value: string): void => this.onChange({ targetPort: value }) })
      PortForwardField({ fieldId: 'ports-listen-port', label: this.draft.direction === 'local' ? this.localized($r('app.string.workspace_phone_listening_port')) : this.localized($r('app.string.workspace_remote_listening_port')),
        value: this.draft.listenPort, placeholder: this.localized($r('app.string.workspace_same_as_target_port_if_left_blank')), numeric: true, error: this.error ? this.portError(this.draft.listenPort, true) : '',
        onChange: (value: string): void => this.onChange({ listenPort: value }) })
      Button({ type: ButtonType.Normal }) {
        Row({ space: M.spaceSm }) {
          WorkbenchIcon({ name: this.draft.advanced ? 'chevron-down' : 'chevron-right', iconSize: M.iconInline })
          Text($r('app.string.workspace_advanced_options')).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
        }
      }.id('ports-advanced').height(M.touchSize).padding(0).backgroundColor(Color.Transparent)
        .onClick((): void => this.onChange({ advanced: !this.draft.advanced })).accessibilityText(this.draft.advanced ? this.localized($r('app.string.workspace_advanced_expanded')) : this.localized($r('app.string.workspace_advanced_collapsed')))
      if (this.draft.advanced) {
        PortForwardField({ fieldId: 'ports-name', label: this.localized($r('app.string.workspace_name_optional')), value: this.draft.name, placeholder: this.localized($r('app.string.workspace_e_g_development_server')),
          onChange: (value: string): void => this.onChange({ name: value }) })
        PortForwardField({ fieldId: 'ports-target-host', label: this.draft.direction === 'local' ? this.localized($r('app.string.workspace_remote_target_address')) : this.localized($r('app.string.workspace_phone_target_address')),
          value: this.draft.targetHost, placeholder: '127.0.0.1', onChange: (value: string): void => this.onChange({ targetHost: value }) })
        Row({ space: M.spaceMd }) {
          Column({ space: M.spaceXs }) {
            Text($r('app.string.workspace_allow_external_access')).fontSize(M.typeBody).fontColor($r('app.color.text_primary'))
            Text(this.draft.external ? this.localized($r('app.string.workspace_listen_on_0_0_0_0_to_allow')) : this.localized($r('app.string.workspace_only_accessible_on_the_device_hosting_the_listener')))
              .fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Toggle({ type: ToggleType.Switch, isOn: this.draft.external }).accessibilityText($r('app.string.workspace_allow_external_access_to_the_forwarded_port'))
            .onChange((value: boolean): void => this.onChange({ external: value }))
        }.width('100%').constraintSize({ minHeight: M.touchSize })
        if (this.draft.direction === 'remote' && this.draft.external) Text($r('app.string.workspace_remote_external_access_requires_gatewayports_on_the_server'))
          .fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
      }
      if (this.error) Text(this.error).fontSize(M.typeCaption).fontColor($r('app.color.error_color'))
      Button(this.draft.existing ? this.localized($r('app.string.workspace_save_changes')) : this.localized($r('app.string.workspace_save_and_start')), { type: ButtonType.Normal })
        .id('ports-save').height(M.touchSize).width('100%').borderRadius(M.controlRadius).fontSize(M.typeBody)
        .enabled(this.editable && this.dirty)
        .backgroundColor(this.dirty ? this.accent : $r('app.color.component_inset'))
        .fontColor(this.dirty ? this.accentContent : $r('app.color.text_muted')).onClick((): void => { this.onSave(); })
    }.width('100%').constraintSize({ maxWidth: M.formMaxWidth }).padding(M.spaceMd).alignItems(HorizontalAlign.Start)
  }
}
