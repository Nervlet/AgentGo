import { HiShellStart } from '../../connections/components/HiShellStart';
import { common } from '@kit.AbilityKit';
import { HiShellLink } from '../../../core/ssh/HiShellLink';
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
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { FormAction } from '../../../shared/components/FormAction';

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

  @State private busy: boolean = false;
  @State private paired: boolean = false;
  @State private exported: boolean = false;
  @State private scriptUri: string = '';
  @State private running: boolean = false;
  @State private linkError: Resource | undefined = undefined;
  private timer: number = -1;
  private revision: number = 0;

  aboutToAppear(): void {
    if (this.isHiShell()) this.refreshLink();
  }
  aboutToDisappear(): void {
    this.revision++;
    clearTimeout(this.timer);
    this.hostEditor.keepDraft();
    SettingsDrafts.flush();
  }

  private async refreshLink(): Promise<void> {
    clearTimeout(this.timer);
    const revision = ++this.revision;
    this.paired = HiShellLink.paired();
    this.exported = HiShellLink.pending();
    this.scriptUri = HiShellLink.scriptUri();
    if (!this.paired && !this.exported) return;
    try {
      const status = await HiShellLink.check();
      if (this.revision !== revision) return;
      this.running = status === 'running';
      this.paired = HiShellLink.paired();
      this.exported = HiShellLink.pending();
      if (this.linkError?.id === $r('app.string.workspace_native_hishell_pair_error').id ||
        (!this.running && this.linkError?.id === $r('app.string.settings_hishell_stop_failed').id)) this.linkError = undefined;
    } catch (_) {
      if (this.revision !== revision) return;
      this.running = false;
      this.linkError = $r('app.string.workspace_native_hishell_pair_error');
    }
    this.timer = setTimeout(() => { this.refreshLink(); }, this.running ? 6000 : 1500);
  }

  private async link(action: 'export' | 'restore' | 'stop' | 'cancel'): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.linkError = undefined;
    clearTimeout(this.timer);
    const revision = ++this.revision;
    try {
      if (action === 'export' || action === 'restore') {
        await HiShellLink.exportScript(this.getUIContext().getHostContext() as common.UIAbilityContext, action === 'restore');
      } else if (action === 'stop') await HiShellLink.stop();
      else await HiShellLink.cancelExport();
    } catch (_) {
      this.linkError = action === 'stop' ? $r('app.string.settings_hishell_stop_failed') : $r('app.string.settings_hishell_new_file');
    } finally {
      this.busy = false;
      if (revision === this.revision) this.refreshLink();
    }
  }

  @Builder private directLink() {
    Column({ space: ComponentMetrics.spaceMd }) {
      this.field(this.localized($r('app.string.settings_name_360')), this.hostEditor.name, 'HiShell',
        (value: string) => { this.hostEditor.name = value; })
      if (this.running) {
        FormFeedback({ message: this.localized($r('app.string.settings_hishell_running')) })
        if (this.scriptUri) {
          FormAction({ actionId: 'hishell-stop', label: this.localized($r('app.string.settings_hishell_stop')), quiet: true,
            available: !this.busy, onAction: () => this.link('stop') })
        }
      } else {
        if (this.exported || this.paired) {
          if (this.scriptUri) {
            FormFeedback({ neutral: true, message: this.localized(this.exported ?
              $r('app.string.settings_hishell_exported') : $r('app.string.settings_hishell_paired')) })
          }
          HiShellStart({ uri: this.scriptUri })
        } else {
          Text(this.localized($r('app.string.settings_hishell_setup_guide'))).fontSize(ComponentMetrics.typeBody)
            .lineHeight(ComponentMetrics.lineBody).fontColor($r('app.color.text_secondary'))
        }
        if (this.exported) {
          FormAction({ actionId: 'hishell-cancel', label: this.localized($r('app.string.workspace_cancel')), quiet: true,
            available: !this.busy, onAction: () => this.link('cancel') })
        } else if (this.paired) {
          Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
            FormAction({ actionId: 'hishell-restore', label: this.localized($r('app.string.settings_hishell_restore')),
              quiet: !!this.scriptUri, available: !this.busy, onAction: () => this.link('restore') }).margin({ right: ComponentMetrics.spaceMd })
            FormAction({ actionId: 'hishell-reset', label: this.localized($r('app.string.settings_hishell_reset')),
              quiet: true, available: !this.busy, onAction: () => this.link('export') })
          }.width('100%')
        } else {
          FormAction({ actionId: 'hishell-export', label: this.localized($r('app.string.settings_hishell_export')),
            available: !this.busy, onAction: () => this.link('export') })
        }
      }
      if (this.linkError) FormFeedback({ message: this.localized(this.linkError), error: true })
    }.alignItems(HorizontalAlign.Start).width('100%')
  }

  @Builder
  private field(label: string, value: string, placeholder: string, changed: (value: string) => void) {
    FormField({ fieldId: 'host-field-' + label, label, value, placeholder, editable: !this.hostEditor.saving,
      onChange: (next: string): void => { changed(next); this.hostEditor.error = ''; this.hostEditor.keepDraft(); } })
  }


  @Builder
  private manageCredentialsMenuLabel() {
    ActionLabel({ label: this.localized($r('app.string.settings_manage_credentials_490')), icon: 'key', textSize: ComponentMetrics.typeLabel, iconSize: ComponentMetrics.iconAction })
      .constraintSize({ minHeight: ComponentMetrics.touchSize })
  }


  @Builder
  private credentialMenu() {
    Menu() {
      MenuItem({ content: this.localized($r('app.string.settings_enter_on_each_connection_491')) }).onClick(() => { this.hostEditor.credentialId = ''; this.hostEditor.keepDraft(); })
      ForEach(this.availableCredentials(), (item: CredentialInfo) => {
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
      Row({ space: ComponentMetrics.spaceSm }) {
        FormAction({ actionId: 'host-delete-cancel', label: this.localized($r('app.string.settings_cancel_180')), available: !this.hostEditor.deleteBusy,
          onAction: (): void => { this.hostEditor.deleteConfirm = false; this.hostEditor.error = ''; } })
        FormAction({ actionId: 'host-delete-confirm', destructive: true, busy: this.hostEditor.deleteBusy,
          label: this.hostEditor.deleteBusy ? this.localized($r('app.string.settings_deleting_495')) : this.localized($r('app.string.settings_confirm_delete_405')),
          onAction: (): void => this.onDelete() })
      }
    }.width('100%').padding(ComponentMetrics.pageInset).constraintSize({ maxWidth: ComponentMetrics.formMaxWidth + ComponentMetrics.pageInset * 2 })
      .alignItems(HorizontalAlign.Start)
  }


  private isHiShell(): boolean { return this.hostEditor.localEnvironment === 'hishell'; }
  private availableCredentials(): CredentialInfo[] {
    return this.credentials.filter((item: CredentialInfo) =>
      item.kind === this.hostEditor.authentication && (!!this.hostEditor.localEnvironment || !item.deviceOnly));
  }

  @Builder private localGuide() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Text(this.localized($r('app.string.settings_only_this_device')))
        .fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text(this.localized($r('app.string.settings_linux_setup_guide')))
        .fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody).fontColor($r('app.color.text_secondary'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder private connectionFields() {
    Column({ space: ComponentMetrics.spaceMd }) {
      this.field(this.localized($r('app.string.settings_name_360')), this.hostEditor.name, this.localized($r('app.string.settings_for_example_mac_mini_496')), (value: string) => { this.hostEditor.name = value; })
      if (this.hostEditor.localEnvironment) {
        FormField({ fieldId: 'host-local-address', label: this.localized($r('app.string.settings_host_address_497')),
          value: this.hostEditor.address, editable: false })
      } else {
        this.field(this.localized($r('app.string.settings_host_address_497')), this.hostEditor.address,
          this.localized($r('app.string.settings_ip_address_or_domain_name_498')), (value: string) => { this.hostEditor.address = value; })
      }
      this.field(this.localized(this.hostEditor.localEnvironment === 'linux' ? $r('app.string.settings_linux_forwarded_port') :
        $r('app.string.settings_port_499')), this.hostEditor.port, this.hostEditor.localEnvironment ? '' : '22',
        (value: string) => { this.hostEditor.port = value; })
      this.field(this.localized($r('app.string.settings_username_500')), this.hostEditor.username,
        this.localized($r('app.string.settings_for_example_dev_501')), (value: string) => { this.hostEditor.username = value; })
    }.width('100%')
  }
  @Builder private authenticationSegment(kind: 'privateKey' | 'password', label: string) {
    Button(label, { type: ButtonType.Normal }).id('host-auth-' + kind).layoutWeight(1).constraintSize({ minHeight: ComponentMetrics.touchSize })
      .padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm }).borderRadius(ComponentMetrics.controlRadius)
      .fontSize(ComponentMetrics.typeBody).fontWeight(this.hostEditor.authentication === kind ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.hostEditor.authentication === kind ? this.appAccentContent : $r('app.color.text_primary'))
      .backgroundColor(this.hostEditor.authentication === kind ? this.appAccent : Color.Transparent)
      .accessibilityText(label + (this.hostEditor.authentication === kind ? this.localized($r('app.string.settings_selected_325')) : this.localized($r('app.string.settings_not_selected_326'))))
      .enabled(!this.hostEditor.saving).onClick(() => { this.hostEditor.chooseAuthentication(kind); })
  }
  @Builder private passwordField() {
    Column({ space: ComponentMetrics.spaceSm }) {
      FormField({ fieldId: 'host-password', identity: this.hostEditor.id, label: this.localized($r('app.string.settings_password_364')),
        value: this.hostEditor.password, secret: true, editable: !this.hostEditor.saving,
        placeholder: this.localized(this.hostEditor.credentialId ? $r('app.string.settings_host_password_saved') : $r('app.string.settings_host_password_optional')),
        onChange: (value: string): void => { this.hostEditor.password = value; this.hostEditor.error = ''; } })
      if (this.hostEditor.credentialId) {
        FormAction({ actionId: 'host-password-clear', label: this.localized($r('app.string.settings_enter_on_each_connection_491')),
          quiet: true, available: !this.hostEditor.saving,
          onAction: (): void => { this.hostEditor.password = ''; this.hostEditor.credentialId = ''; this.hostEditor.keepDraft(); } })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private authenticationFields() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Row() {
          this.authenticationSegment('privateKey', this.localized($r('app.string.settings_ssh_key_365')))
          this.authenticationSegment('password', this.localized($r('app.string.settings_password_364')))
        }.width('100%').constraintSize({ maxWidth: AUTHENTICATION_CONTROL_MAX_WIDTH })
          .backgroundColor($r('app.color.component_inset'))
          .border({ width: 1, color: $r('app.color.component_border'), radius: ComponentMetrics.controlRadius }).clip(true)
      if (this.hostEditor.authentication === 'password') this.passwordField()
      else {
      Text(this.localized($r('app.string.settings_login_credentials_408'))).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).padding({ top: ComponentMetrics.spaceMd })
      Button({ type: ButtonType.Normal }) {
        Row({ space: ComponentMetrics.spaceSm }) {
          Text(this.hostEditor.credentialId ? (this.credentials.find((item: CredentialInfo) => item.id === this.hostEditor.credentialId)?.name ?? this.localized($r('app.string.settings_credentials_unavailable_select_again_502'))) : this.localized($r('app.string.settings_enter_on_each_connection_491')))
            .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          WorkbenchIcon({ name: 'chevron-down', iconSize: ComponentMetrics.iconInline })
        }.width('100%')
      }.id('host-credential-select').constraintSize({ minHeight: ComponentMetrics.touchSize }).width('100%')
        .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd }).borderRadius(ComponentMetrics.controlRadius)
        .backgroundColor($r('app.color.component_inset'))
        .border({ width: 1, color: $r('app.color.component_border'), radius: ComponentMetrics.controlRadius })
        .enabled(!this.hostEditor.saving).bindMenu(this.credentialMenu)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private hostForm() {
    Column({ space: ComponentMetrics.spaceXl }) {
      if (this.isHiShell()) {
        SettingsSection({ title: this.localized($r('app.string.settings_hishell_title')), body: () => { this.directLink(); } })
      } else {
        if (this.hostEditor.localEnvironment) this.localGuide()
        SettingsSection({ title: this.localized($r('app.string.settings_address')), body: () => { this.connectionFields(); } })
        SettingsSection({ title: this.localized($r('app.string.settings_authentication_503')), body: () => { this.authenticationFields(); } })
      }
      if (this.hostEditor.error) FormFeedback({ message: this.hostEditor.error, error: true }).id('host-error')
      SettingsSaveBar({ actionId: 'host-save', label: this.localized($r('app.string.settings_save_170')),
        status: this.hostEditor.dirty() ? '' : this.hostEditor.id ? this.localized($r('app.string.settings_saved_225')) : '',
        actionEnabled: !this.hostEditor.deleteBusy && !this.busy && (!this.isHiShell() || (this.paired && !this.exported)),
        busy: this.hostEditor.saving, onSave: () => this.onSave() })
      FormAction({ actionId: 'host-test', label: this.localized($r('app.string.settings_test_connection_286')), icon: 'terminal',
        available: !this.hostEditor.saving && !this.busy && (!this.isHiShell() || this.running),
        onAction: (): void => this.onTest() })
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
