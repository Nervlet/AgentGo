import { HiShellStart } from './HiShellStart';
import { localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { nativeSshMessage } from '../../../core/ssh/NativeSshMessages';
import { localized } from '../../../shared/i18n/Localization';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { FormField } from '../../../shared/components/FormField';
import { IconButton } from '../../../shared/components/IconButton';
import { FormAction } from '../../../shared/components/FormAction';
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
  @Prop terminalSurface: boolean = false;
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
    if (!this.authModeTouched) this.manual = this.availableCredentials().length === 0 && !this.selectedId();
  }
  private selectedId(): string { return this.selectedCredentialId || this.host.credentialId || ''; }
  private availableCredentials(): CredentialInfo[] {
    return this.credentials.filter((item: CredentialInfo) => (!!this.host.localEnvironment || !item.deviceOnly) &&
      (this.host.localEnvironment !== 'hishell' || item.kind === 'privateKey'));
  }
  private selectedCredential(): CredentialInfo | undefined {
    return this.availableCredentials().find((item: CredentialInfo) => item.id === this.selectedId());
  }
  private selectMode(manual: boolean): void {
    this.authModeTouched = true; this.manual = manual; this.secret = ''; this.passphrase = '';
  }
  @Builder private manageCredentialsLabel() {
    ActionLabel({ label: this.localized($r('app.string.workspace_manage_credentials')), icon: 'key', textSize: 16, iconSize: 18 })
      .constraintSize({ minHeight: ComponentMetrics.touchSize })
  }
  @Builder private credentialMenu() {
    Menu() {
      ForEach(this.availableCredentials(), (item: CredentialInfo) => {
        MenuItem({ content: item.name + ' · ' + (item.kind === 'privateKey' ? item.algorithm : this.localized($r('app.string.workspace_password'))) })
          .onClick(() => { this.selectMode(false); this.kind = item.kind; this.onSelectCredential(item); })
      }, (item: CredentialInfo) => item.id)
      if (this.allowCredentialManagement) {
        MenuItem(this.manageCredentialsLabel)
          .constraintSize({ minHeight: ComponentMetrics.touchSize }).accessibilityText($r('app.string.workspace_import_generate_or_manage_credentials')).onClick(this.onManageCredentials)
      }
    }
  }
  aboutToDisappear(): void { this.secret = ''; this.passphrase = ''; }
  private passwordPrompt(): boolean {
    return this.host.authentication === 'password' && !this.credentialBusy &&
      (this.state.phase === 'auth' || (this.state.phase === 'authenticating' && this.secret.length > 0));
  }
  private passwordError(): string {
    if (!this.passwordPrompt() || this.state.phase !== 'auth') return '';
    const message = this.connectionMessage();
    return message === this.localized($r('app.string.workspace_native_awaiting_authentication')) ? '' : message;
  }
  @Builder private passwordAuthentication() {
    FormField({ fieldId: 'ssh-password', label: this.localized($r('app.string.workspace_ssh_login_password')), value: this.secret,
      secret: true, error: this.passwordError(), editable: this.state.phase === 'auth',
      onChange: (value: string): void => { this.secret = value; } })
    FormAction({ actionId: 'ssh-authenticate', label: this.authActionLabel || this.localized($r('app.string.workspace_authenticate_and_open_terminal')),
      primary: true, busy: this.state.phase === 'authenticating', available: this.secret.length > 0,
      onAction: (): void => this.onAuthenticate('password', this.secret, '') })
  }
  private inlineProgress(): boolean {
    if (!this.terminalSurface || this.passwordPrompt()) return false;
    const phase = this.state.phase;
    return phase === 'connecting' || phase === 'authenticating' || (phase === 'auth' && this.credentialBusy) ||
      (phase === 'verify' && this.state.requiresInteraction === false);
  }

  @Builder private connectionForm() {
    Scroll() {
      Column({ space: 12 }) {
        WorkbenchIcon({ name: this.state.phase === 'verify' ? 'shield' : 'server', iconSize: 24 })
        Text(this.host.name).fontSize(ComponentMetrics.typeHeading).lineHeight(ComponentMetrics.lineHeading).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        if (this.host.localEnvironment !== 'hishell') Text(this.host.username + '@' + this.host.hostname + ':' + this.host.port)
          .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).wordBreak(WordBreak.BREAK_ALL)
        if (!this.passwordError()) Text(this.connectionMessage()).fontSize(ComponentMetrics.typeBody)
          .lineHeight(ComponentMetrics.lineBody).fontColor($r('app.color.text_secondary'))
        if (this.host.localEnvironment === 'hishell' && this.state.nativeMessage === '[AGENTGO_NATIVE:workspace_native_hishell_offline]') {
          HiShellStart({ retry: this.terminalSurface, onReady: () => this.onConnect() })
        } else if (this.host.localEnvironment && (this.state.phase === 'error' || this.state.phase === 'failed')) {
          Text(this.localized(this.host.localEnvironment === 'hishell' ? $r('app.string.settings_hishell_service_hint') :
            $r('app.string.settings_linux_service_hint'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
        }
        if (this.state.phase === 'verify') {
          Text(this.state.previousFingerprint && this.state.previousFingerprint !== this.state.fingerprint ?
            this.localized($r('app.string.workspace_the_host_key_has_changed_verify_the_new')) : this.localized($r('app.string.workspace_first_connection_verify_this_host_s_fingerprint')))
            .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.warning_color')).width('100%')
          if (this.state.previousFingerprint && this.state.previousFingerprint !== this.state.fingerprint) {
            Text(this.localized($r('app.string.workspace_previous_fingerprint_2'), this.state.previousFingerprint)).fontSize(ComponentMetrics.typeCaption).fontFamily('monospace')
              .fontColor($r('app.color.text_muted')).wordBreak(WordBreak.BREAK_ALL).width('100%')
          }
          Text(this.state.keyType + '\n' + this.state.fingerprint).id('ssh-fingerprint').fontSize(ComponentMetrics.typeCaption).fontFamily('monospace')
            .lineHeight(20).wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_primary'))
            .padding(10).backgroundColor($r('app.color.raised_background')).borderRadius(ComponentMetrics.controlRadius).width('100%').copyOption(CopyOptions.LocalDevice)
            .attributeModifier(localSelectionCopy)
          FormAction({ actionId: 'ssh-trust', label: this.localized($r('app.string.workspace_trust_fingerprint_and_continue')), primary: true, onAction: this.onTrust })
        } else if (this.passwordPrompt()) {
          this.passwordAuthentication()
        } else if (this.state.phase === 'auth' && !this.credentialBusy) {
          Row({ space: 8 }) {
            Button($r('app.string.workspace_saved_credentials'), { type: ButtonType.Normal }).id('ssh-saved-auth').constraintSize({ minHeight: ComponentMetrics.touchSize }).layoutWeight(1).fontSize(ComponentMetrics.typeBody)
              .borderRadius(ComponentMetrics.controlRadius)
              .backgroundColor(!this.manual ? $r('app.color.selected_background') : Color.Transparent)
              .fontColor($r('app.color.text_primary')).enabled(!this.credentialBusy).onClick(() => this.selectMode(false))
            Button($r('app.string.workspace_enter_for_this_connection'), { type: ButtonType.Normal }).id('ssh-manual-auth').constraintSize({ minHeight: ComponentMetrics.touchSize }).layoutWeight(1).fontSize(ComponentMetrics.typeBody)
              .borderRadius(ComponentMetrics.controlRadius)
              .backgroundColor(this.manual ? $r('app.color.selected_background') : Color.Transparent)
              .fontColor($r('app.color.text_primary')).enabled(!this.credentialBusy).onClick(() => this.selectMode(true))
          }.width('100%')
          if (!this.manual) {
            if (this.availableCredentials().length > 0) {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 8 }) {
                  Text(this.selectedCredential()?.name ?? (this.selectedId() ? this.localized($r('app.string.workspace_the_original_credential_is_unavailable_select_another')) : this.localized($r('app.string.workspace_select_saved_credentials'))))
                    .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
                  WorkbenchIcon({ name: 'chevron-down', iconSize: 16 })
                }.width('100%')
              }.id('ssh-credential-select').constraintSize({ minHeight: ComponentMetrics.touchSize }).width('100%').padding({ left: 12, right: 12 })
                .borderRadius(ComponentMetrics.controlRadius)
                .backgroundColor($r('app.color.raised_background')).enabled(!this.credentialBusy).bindMenu(this.credentialMenu)
              Text($r('app.string.workspace_used_only_for_this_connection_the_default_credentials')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
              FormAction({ actionId: 'ssh-use-saved', label: this.localized($r('app.string.workspace_retry_selected_credentials')), icon: 'refresh', primary: true,
                accessibilityLabel: this.localized($r('app.string.workspace_retry_ssh_connection_with_selected_credentials')),
                available: !this.credentialBusy && this.selectedCredential() !== undefined, onAction: this.onUseSaved })
            } else {
              Text($r('app.string.workspace_no_saved_keys_or_passwords_yet_add_one')).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
            }
            if (this.allowCredentialManagement) {
              FormAction({ actionId: 'ssh-manage-credentials', label: this.localized($r('app.string.workspace_manage_credentials')), icon: 'key',
                accessibilityLabel: this.localized($r('app.string.workspace_import_generate_or_manage_credentials')),
                available: !this.credentialBusy, onAction: this.onManageCredentials })
            }
          } else {
          if (this.host.localEnvironment !== 'hishell') Row({ space: 8 }) {
            Button($r('app.string.workspace_password'), { type: ButtonType.Normal }).constraintSize({ minHeight: ComponentMetrics.touchSize }).layoutWeight(1)
              .fontSize(ComponentMetrics.typeBody).borderRadius(ComponentMetrics.controlRadius)
              .backgroundColor(this.kind === 'password' ? $r('app.color.selected_background') : Color.Transparent)
              .fontColor($r('app.color.text_primary')).onClick(() => { this.kind = 'password'; this.secret = ''; this.passphrase = ''; })
            Button($r('app.string.workspace_private_key'), { type: ButtonType.Normal }).constraintSize({ minHeight: ComponentMetrics.touchSize }).layoutWeight(1)
              .fontSize(ComponentMetrics.typeBody).borderRadius(ComponentMetrics.controlRadius)
              .backgroundColor(this.kind === 'privateKey' ? $r('app.color.selected_background') : Color.Transparent)
              .fontColor($r('app.color.text_primary')).onClick(() => { this.kind = 'privateKey'; this.secret = ''; this.passphrase = ''; })
          }.width('100%')
          if (this.kind === 'password') {
            TextInput({ text: this.secret, placeholder: this.localized($r('app.string.workspace_ssh_login_password')) }).id('ssh-password').type(InputType.Password)
              .constraintSize({ minHeight: ComponentMetrics.touchSize }).fontSize(ComponentMetrics.typeBody).backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
              .onChange((value: string) => { this.secret = value; })
          } else {
            TextArea({ text: this.secret, placeholder: this.localized($r('app.string.workspace_paste_the_complete_openssh_pem_private_key')) }).id('ssh-private-key').height(112)
              .fontSize(ComponentMetrics.typeCaption).fontFamily('monospace').backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
              .onChange((value: string) => { this.secret = value; })
            TextInput({ text: this.passphrase, placeholder: this.localized($r('app.string.workspace_private_key_passphrase_if_any')) }).id('ssh-key-passphrase').type(InputType.Password)
              .constraintSize({ minHeight: ComponentMetrics.touchSize }).fontSize(ComponentMetrics.typeBody).backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
              .onChange((value: string) => { this.passphrase = value; })
          }
          Text($r('app.string.workspace_credentials_are_used_only_for_this_connection_and')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
          FormAction({ actionId: 'ssh-authenticate', label: this.authActionLabel || this.localized($r('app.string.workspace_authenticate_and_open_terminal')), icon: 'link',
            primary: true, available: this.secret.length > 0, onAction: () => {
              this.onAuthenticate(this.kind, this.secret, this.passphrase); this.secret = ''; this.passphrase = '';
            } })
          }
        } else if (this.credentialBusy || this.state.phase === 'connecting' || this.state.phase === 'authenticating') {
          LoadingProgress().width(28).height(28)
        } else {
          FormAction({ actionId: 'ssh-connect', label: this.state.phase === 'idle' ? this.localized($r('app.string.workspace_connect_ssh')) : this.localized($r('app.string.workspace_reconnect')),
            icon: this.state.phase === 'idle' ? 'link' : 'refresh', primary: true,
            accessibilityLabel: this.state.phase === 'idle' ? this.localized($r('app.string.workspace_connect_ssh')) : this.localized($r('app.string.workspace_reconnect_ssh')),
            onAction: this.onConnect })
        }
        if (this.state.phase === 'verify' || this.state.phase === 'auth' || this.state.phase === 'connecting' || this.state.phase === 'authenticating') {
          FormAction({ actionId: 'ssh-cancel', label: this.localized($r('app.string.workspace_cancel_connection')), quiet: true, onAction: this.onCancel })
        }
      }.width('100%').constraintSize({ maxWidth: 440 }).padding(20).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
  }

  build() {
    if (this.inlineProgress()) {
      Stack({ alignContent: Alignment.TopStart }) {
        Row({ space: ComponentMetrics.spaceSm }) {
          LoadingProgress().width(ComponentMetrics.iconInline).height(ComponentMetrics.iconInline).color($r('app.color.terminal_secondary'))
          Text($r('app.string.workspace_connecting')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.terminal_secondary'))
          IconButton({ buttonId: 'ssh-cancel', label: this.localized($r('app.string.workspace_cancel_connection')),
            icon: 'close', iconSize: ComponentMetrics.iconSmall, color: $r('app.color.terminal_secondary'), subtleHover: true, onAction: this.onCancel })
        }.id('terminal-connect-progress').padding({ left: ComponentMetrics.spaceMd })
      }.width('100%').height('100%').backgroundColor($r('app.color.terminal_background'))
    } else {
      this.connectionForm()
    }
  }
}
