import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { nativeSshMessage } from '../../../core/ssh/NativeSshMessages';
import { localized } from '../../../shared/i18n/Localization';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
@Component
export struct SshConnectionPane {
  private connectionMessage(): string {
    this.appLanguageRevision;
    return nativeSshMessage(this.state.nativeMessage ?? this.state.message);
  }

  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop host: HostProfile;
  @Prop state: SshConnectionState;
  @Prop @Watch('onCredentialsChanged') credentials: CredentialInfo[] = [];
  @Prop @Watch('onCredentialsChanged') selectedCredentialId: string = '';
  @Prop credentialBusy: boolean = false;
  @Prop allowCredentialManagement: boolean = true;
  @Prop authActionLabel: string = '';
  onSelectCredential: (credential: CredentialInfo) => void = (_credential: CredentialInfo): void => {};
  onManageCredentials: () => void = (): void => {};
  onConnect: () => void = (): void => {};
  onCancel: () => void = (): void => {};
  onTrust: () => void = (): void => {};
  onAuthenticate: (kind: string, secret: string, passphrase: string) => void = (): void => {};
  onUseSaved: () => void = (): void => {};
  @State private manual: boolean = false;
  @State private kind: string = 'password';
  @State private secret: string = '';
  @State private passphrase: string = '';
  private authModeTouched: boolean = false;
  aboutToAppear(): void { this.kind = this.host.authentication; this.onCredentialsChanged(); }
  private onCredentialsChanged(): void {
    if (!this.authModeTouched) this.manual = this.credentials.length === 0 && !this.selectedId();
  }
  private selectedId(): string { return this.selectedCredentialId || this.host.credentialId || ''; }
  private selectedCredential(): CredentialInfo | undefined { return this.credentials.find((item: CredentialInfo) => item.id === this.selectedId()); }
  private selectMode(manual: boolean): void {
    this.authModeTouched = true; this.manual = manual; this.secret = ''; this.passphrase = '';
  }
  @Builder private manageCredentialsLabel() {
    ActionLabel({ label: this.localized($r('app.string.workspace_manage_credentials')), icon: 'key', textSize: 16, iconSize: 18 }).height(44)
  }
  @Builder private credentialMenu() {
    Menu() {
      ForEach(this.credentials, (item: CredentialInfo) => {
        MenuItem({ content: item.name + ' · ' + (item.kind === 'privateKey' ? item.algorithm : this.localized($r('app.string.workspace_password'))) })
          .onClick(() => { this.selectMode(false); this.kind = item.kind; this.onSelectCredential(item); })
      }, (item: CredentialInfo) => item.id)
      if (this.allowCredentialManagement) {
        MenuItem(this.manageCredentialsLabel)
          .height(44).accessibilityText($r('app.string.workspace_import_generate_or_manage_credentials')).onClick(this.onManageCredentials)
      }
    }
  }
  aboutToDisappear(): void { this.secret = ''; this.passphrase = ''; }
  build() {
    Scroll() {
      Column({ space: 12 }) {
        WorkbenchIcon({ name: this.state.phase === 'verify' ? 'shield' : 'server', iconSize: 24 })
        Text(this.host.name).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text(this.host.username + '@' + this.host.hostname + ':' + this.host.port)
          .fontSize(12).fontColor($r('app.color.text_secondary')).wordBreak(WordBreak.BREAK_ALL)
        Text(this.connectionMessage()).fontSize(13).lineHeight(20).fontColor($r('app.color.text_secondary'))
        if (this.state.phase === 'verify') {
          Text(this.state.previousFingerprint && this.state.previousFingerprint !== this.state.fingerprint ?
            this.localized($r('app.string.workspace_the_host_key_has_changed_verify_the_new')) : this.localized($r('app.string.workspace_first_connection_verify_this_host_s_fingerprint')))
            .fontSize(12).lineHeight(20).fontColor($r('app.color.warning_color')).width('100%')
          if (this.state.previousFingerprint && this.state.previousFingerprint !== this.state.fingerprint) {
            Text(this.localized($r('app.string.workspace_previous_fingerprint_2'), this.state.previousFingerprint)).fontSize(ComponentMetrics.typeCaption).fontFamily('monospace')
              .fontColor($r('app.color.text_muted')).wordBreak(WordBreak.BREAK_ALL).width('100%')
          }
          Text(this.state.keyType + '\n' + this.state.fingerprint).id('ssh-fingerprint').fontSize(12).fontFamily('monospace')
            .lineHeight(20).wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_primary'))
            .padding(10).backgroundColor($r('app.color.raised_background')).borderRadius(8).width('100%').copyOption(CopyOptions.InApp)
          Button($r('app.string.workspace_trust_fingerprint_and_continue'), { type: ButtonType.Normal }).id('ssh-trust').width('100%').height(44)
            .fontSize(13).borderRadius(8).backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background')).onClick(this.onTrust)
        } else if (this.state.phase === 'auth' && !this.credentialBusy) {
          Row({ space: 8 }) {
            Button($r('app.string.workspace_saved_credentials'), { type: ButtonType.Normal }).id('ssh-saved-auth').height(44).layoutWeight(1).fontSize(13)
              .backgroundColor(!this.manual ? $r('app.color.selected_background') : Color.Transparent)
              .fontColor($r('app.color.text_primary')).enabled(!this.credentialBusy).onClick(() => this.selectMode(false))
            Button($r('app.string.workspace_enter_for_this_connection'), { type: ButtonType.Normal }).id('ssh-manual-auth').height(44).layoutWeight(1).fontSize(13)
              .backgroundColor(this.manual ? $r('app.color.selected_background') : Color.Transparent)
              .fontColor($r('app.color.text_primary')).enabled(!this.credentialBusy).onClick(() => this.selectMode(true))
          }.width('100%')
          if (!this.manual) {
            if (this.credentials.length > 0) {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 8 }) {
                  Text(this.selectedCredential()?.name ?? (this.selectedId() ? this.localized($r('app.string.workspace_the_original_credential_is_unavailable_select_another')) : this.localized($r('app.string.workspace_select_saved_credentials'))))
                    .fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
                  WorkbenchIcon({ name: 'chevron-down', iconSize: 16 })
                }.width('100%')
              }.id('ssh-credential-select').height(44).width('100%').padding({ left: 12, right: 12 })
                .backgroundColor($r('app.color.raised_background')).enabled(!this.credentialBusy).bindMenu(this.credentialMenu)
              Text($r('app.string.workspace_used_only_for_this_connection_the_default_credentials')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
              Button({ type: ButtonType.Normal }) {
                ActionLabel({ label: this.localized($r('app.string.workspace_retry_selected_credentials')), icon: 'refresh', color: $r('app.color.app_background'), textSize: 13 })
              }.id('ssh-use-saved').height(44).width('100%').accessibilityText($r('app.string.workspace_retry_ssh_connection_with_selected_credentials'))
                .backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background'))
                .enabled(!this.credentialBusy && this.selectedCredential() !== undefined).onClick(this.onUseSaved)
            } else {
              Text($r('app.string.workspace_no_saved_keys_or_passwords_yet_add_one')).fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
            }
            if (this.allowCredentialManagement) {
            Button({ type: ButtonType.Normal }) {
              ActionLabel({ label: this.localized($r('app.string.workspace_manage_credentials')), icon: 'key', textSize: 13 })
            }.id('ssh-manage-credentials').height(44).width('100%').accessibilityText($r('app.string.workspace_import_generate_or_manage_credentials'))
              .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).enabled(!this.credentialBusy).onClick(this.onManageCredentials)
            }
          } else {
          Row({ space: 8 }) {
            Button($r('app.string.workspace_password'), { type: ButtonType.Normal }).height(44).layoutWeight(1).fontSize(13).borderRadius(8)
              .backgroundColor(this.kind === 'password' ? $r('app.color.selected_background') : Color.Transparent)
              .fontColor($r('app.color.text_primary')).onClick(() => { this.kind = 'password'; this.secret = ''; this.passphrase = ''; })
            Button($r('app.string.workspace_private_key'), { type: ButtonType.Normal }).height(44).layoutWeight(1).fontSize(13).borderRadius(8)
              .backgroundColor(this.kind === 'privateKey' ? $r('app.color.selected_background') : Color.Transparent)
              .fontColor($r('app.color.text_primary')).onClick(() => { this.kind = 'privateKey'; this.secret = ''; this.passphrase = ''; })
          }.width('100%')
          if (this.kind === 'password') {
            TextInput({ text: this.secret, placeholder: this.localized($r('app.string.workspace_ssh_login_password')) }).id('ssh-password').type(InputType.Password)
              .height(44).fontSize(14).backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
              .onChange((value: string) => { this.secret = value; })
          } else {
            TextArea({ text: this.secret, placeholder: this.localized($r('app.string.workspace_paste_the_complete_openssh_pem_private_key')) }).id('ssh-private-key').height(112)
              .fontSize(12).fontFamily('monospace').backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
              .onChange((value: string) => { this.secret = value; })
            TextInput({ text: this.passphrase, placeholder: this.localized($r('app.string.workspace_private_key_passphrase_if_any')) }).id('ssh-key-passphrase').type(InputType.Password)
              .height(44).fontSize(14).backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
              .onChange((value: string) => { this.passphrase = value; })
          }
          Text($r('app.string.workspace_credentials_are_used_only_for_this_connection_and')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: this.authActionLabel || this.localized($r('app.string.workspace_authenticate_and_open_terminal')), icon: 'link', color: $r('app.color.app_background'), textSize: 13 })
          }.id('ssh-authenticate').width('100%').height(44).accessibilityText(this.authActionLabel || this.localized($r('app.string.workspace_authenticate_and_open_terminal')))
            .borderRadius(8).backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background'))
            .enabled(this.secret.length > 0).onClick(() => {
              this.onAuthenticate(this.kind, this.secret, this.passphrase); this.secret = ''; this.passphrase = '';
            })
          }
        } else if (this.credentialBusy || this.state.phase === 'connecting' || this.state.phase === 'authenticating') {
          LoadingProgress().width(28).height(28)
        } else {
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: this.state.phase === 'idle' ? this.localized($r('app.string.workspace_connect_ssh')) : this.localized($r('app.string.workspace_reconnect')),
              icon: this.state.phase === 'idle' ? 'link' : 'refresh', color: $r('app.color.app_background'), textSize: 13 })
          }.id('ssh-connect').accessibilityText(this.state.phase === 'idle' ? this.localized($r('app.string.workspace_connect_ssh')) : this.localized($r('app.string.workspace_reconnect_ssh')))
            .width('100%').height(44).borderRadius(8).backgroundColor($r('app.color.text_primary'))
            .fontColor($r('app.color.app_background')).onClick(this.onConnect)
        }
        if (this.state.phase === 'verify' || this.state.phase === 'auth' || this.state.phase === 'connecting' || this.state.phase === 'authenticating') {
          Button($r('app.string.workspace_cancel_connection'), { type: ButtonType.Normal }).id('ssh-cancel').height(44).fontSize(12).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.text_secondary')).onClick(this.onCancel)
        }
      }.width('100%').constraintSize({ maxWidth: 440 }).padding(20).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
  }
}
