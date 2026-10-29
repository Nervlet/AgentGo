import { localized } from '../../../shared/i18n/Localization';
import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { FormField } from '../../../shared/components/FormField';
import { SettingsSection } from './SettingsSection';
import { SettingsSaveBar } from './SettingsSaveBar';
import { HostEditorState } from '../model/HostEditorState';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';

/** Keeps the two-option authentication control compact on wide forms. */
const AUTHENTICATION_CONTROL_MAX_WIDTH: number = 360;

@Component
export struct HostEditor {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @StorageProp('appAccentColor') private appAccent: string = '#355ADB';
  @StorageProp('appAccentContent') private appAccentContent: string = '#FFFFFF';
  @ObjectLink hostEditor: HostEditorState;
  @Prop viewportWidth: number = 400;
  @Prop credentials: CredentialInfo[] = [];
  @Prop savedName: string = '';
  @Prop removalDescription: string = '';
  onManageCredentials: (kind: string) => void = (_kind: string): void => {};
  onTest: () => void = (): void => {};
  onSave: () => void = (): void => {};
  onDelete: () => void = (): void => {};

  aboutToDisappear(): void { this.hostEditor.keepDraft(); SettingsDrafts.flush(); }

  @Builder
  private field(label: string, value: string, placeholder: string, changed: (value: string) => void) {
    FormField({ fieldId: 'host-field-' + label, label, value, placeholder,
      onChange: (next: string): void => { changed(next); this.hostEditor.keepDraft(); } })
  }


  @Builder
  private manageCredentialsMenuLabel() {
    ActionLabel({ label: this.localized($r('app.string.settings_manage_credentials_490')), icon: 'key', textSize: 16, iconSize: 18 }).height(44)
  }


  @Builder
  private credentialMenu() {
    Menu() {
      MenuItem({ content: this.localized($r('app.string.settings_enter_on_each_connection_491')) }).onClick(() => { this.hostEditor.credentialId = ''; this.hostEditor.keepDraft(); })
      ForEach(this.credentials.filter((item: CredentialInfo) => item.kind === this.hostEditor.authentication), (item: CredentialInfo) => {
        MenuItem({ content: item.name }).onClick(() => { this.hostEditor.credentialId = item.id; this.hostEditor.keepDraft(); })
      }, (item: CredentialInfo) => item.id)
      MenuItem(this.manageCredentialsMenuLabel).accessibilityText(this.localized($r('app.string.settings_manage_keys_passwords_492'))).onClick(() => {
        this.onManageCredentials(this.hostEditor.authentication);
      })
    }
  }


  @Builder
  private hostRemovalConfirmation() {
    Column({ space: ComponentMetrics.spaceLg }) {
      Text(this.localized($r('app.string.settings_delete_connection_named'), this.savedName))
        .fontSize(ComponentMetrics.typeHeading).lineHeight(ComponentMetrics.lineHeading).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text(this.removalDescription).id('host-delete-impact').fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody).fontColor($r('app.color.text_primary'))
      Text(this.localized($r('app.string.settings_deleted_local_records_cannot_be_recovered_keys_passwords_remote_p_494')))
        .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      if (this.hostEditor.error) Text(this.hostEditor.error).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.error_color'))
      Row({ space: 12 }) {
        Button(this.localized($r('app.string.settings_cancel_180')), { type: ButtonType.Normal }).id('host-delete-cancel').height(44).layoutWeight(1).borderRadius(8)
          .fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.raised_background')).enabled(!this.hostEditor.deleteBusy)
          .onClick(() => { this.hostEditor.deleteConfirm = false; this.hostEditor.error = ''; })
        Button(this.hostEditor.deleteBusy ? this.localized($r('app.string.settings_deleting_495')) : this.localized($r('app.string.settings_confirm_delete_405')), { type: ButtonType.Normal }).id('host-delete-confirm')
          .height(44).layoutWeight(1).borderRadius(8).fontColor($r('app.color.error_color'))
          .backgroundColor($r('app.color.raised_background')).enabled(!this.hostEditor.deleteBusy).onClick(() => this.onDelete())
      }.width('100%')
    }.width('100%').padding(ComponentMetrics.pageInset).constraintSize({ maxWidth: ComponentMetrics.formMaxWidth + ComponentMetrics.pageInset * 2 })
      .alignItems(HorizontalAlign.Start)
  }


  @Builder private connectionFields() {
    Column({ space: 14 }) {
      this.field(this.localized($r('app.string.settings_name_360')), this.hostEditor.name, this.localized($r('app.string.settings_for_example_mac_mini_496')), (value: string) => { this.hostEditor.name = value; })
      this.field(this.localized($r('app.string.settings_host_address_497')), this.hostEditor.address, this.localized($r('app.string.settings_ip_address_or_domain_name_498')), (value: string) => { this.hostEditor.address = value; })
      this.field(this.localized($r('app.string.settings_port_499')), this.hostEditor.port, '22', (value: string) => { this.hostEditor.port = value; })
      this.field(this.localized($r('app.string.settings_username_500')), this.hostEditor.username, this.localized($r('app.string.settings_for_example_dev_501')), (value: string) => { this.hostEditor.username = value; })
    }.width('100%')
  }
  @Builder private authenticationSegment(kind: 'privateKey' | 'password', label: string) {
    Button(label, { type: ButtonType.Normal }).id('host-auth-' + kind).layoutWeight(1).height(ComponentMetrics.touchSize)
      .padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm }).borderRadius(ComponentMetrics.controlRadius)
      .fontSize(ComponentMetrics.typeBody).fontWeight(this.hostEditor.authentication === kind ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.hostEditor.authentication === kind ? this.appAccentContent : $r('app.color.text_primary'))
      .backgroundColor(this.hostEditor.authentication === kind ? this.appAccent : Color.Transparent)
      .accessibilityText(label + (this.hostEditor.authentication === kind ? this.localized($r('app.string.settings_selected_325')) : this.localized($r('app.string.settings_not_selected_326'))))
      .onClick(() => { this.hostEditor.chooseAuthentication(kind); })
  }
  @Builder private authenticationFields() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Row() {
        this.authenticationSegment('privateKey', this.localized($r('app.string.settings_ssh_key_365')))
        this.authenticationSegment('password', this.localized($r('app.string.settings_password_364')))
      }.width('100%').constraintSize({ maxWidth: AUTHENTICATION_CONTROL_MAX_WIDTH }).borderRadius(ComponentMetrics.controlRadius)
        .backgroundColor($r('app.color.component_inset')).border({ width: 1, color: $r('app.color.component_border') }).clip(true)
      Text(this.localized($r('app.string.settings_login_credentials_408'))).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).padding({ top: ComponentMetrics.spaceMd })
      Button({ type: ButtonType.Normal }) {
        Row({ space: ComponentMetrics.spaceSm }) {
          Text(this.hostEditor.credentialId ? (this.credentials.find((item: CredentialInfo) => item.id === this.hostEditor.credentialId)?.name ?? this.localized($r('app.string.settings_credentials_unavailable_select_again_502'))) : this.localized($r('app.string.settings_enter_on_each_connection_491')))
            .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          WorkbenchIcon({ name: 'chevron-down', iconSize: ComponentMetrics.iconInline })
        }.width('100%')
      }.id('host-credential-select').height(ComponentMetrics.touchSize).width('100%')
        .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd }).borderRadius(ComponentMetrics.controlRadius)
        .backgroundColor($r('app.color.component_inset'))
        .border({ width: 1, color: $r('app.color.component_border'), radius: ComponentMetrics.controlRadius })
        .bindMenu(this.credentialMenu)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private hostForm() {
    Column({ space: ComponentMetrics.spaceXl }) {
      SettingsSection({ title: this.localized($r('app.string.settings_connections_47')), body: () => { this.connectionFields(); } })
      SettingsSection({ title: this.localized($r('app.string.settings_authentication_503')), body: () => { this.authenticationFields(); } })
      if (this.hostEditor.error) Text(this.hostEditor.error).id('host-error').fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.error_color'))
      SettingsSaveBar({ actionId: 'host-save', label: this.localized($r('app.string.settings_save_170')), status: this.hostEditor.dirty() ? this.localized($r('app.string.settings_draft_preserved_automatically_takes_effect_after_saving_173')) : this.hostEditor.id ? this.localized($r('app.string.settings_saved_225')) : '',
        actionEnabled: !this.hostEditor.deleteBusy, onSave: () => this.onSave() })
      Button({ type: ButtonType.Normal }) {
        ActionLabel({ label: this.localized($r('app.string.settings_connect_and_open_terminal_504')), icon: 'terminal', color: this.appAccent, textSize: ComponentMetrics.typeBody })
      }.accessibilityText(this.localized($r('app.string.settings_connect_and_open_terminal_504'))).id('host-test').height(ComponentMetrics.touchSize)
        .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd }).borderRadius(ComponentMetrics.controlRadius)
        .backgroundColor(Color.Transparent).onClick(() => this.onTest())
    }.padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.pageInset }).width('100%')
      .constraintSize({ maxWidth: ComponentMetrics.formMaxWidth + ComponentMetrics.pageInset * 2 }).alignItems(HorizontalAlign.Start)
  }


  build() {
    Column() {
      if (this.hostEditor.deleteConfirm) this.hostRemovalConfirmation()
      else this.hostForm()
    }.width('100%')
  }
}
