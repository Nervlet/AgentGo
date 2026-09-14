import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
@Component
export struct SshConnectionPane {
  @Prop host: HostProfile;
  @Prop state: SshConnectionState;
  @Prop @Watch('onCredentialsChanged') credentials: CredentialInfo[] = [];
  @Prop @Watch('onCredentialsChanged') selectedCredentialId: string = '';
  @Prop credentialBusy: boolean = false;
  @Prop allowCredentialManagement: boolean = true;
  @Prop authActionLabel: string = '认证并打开终端';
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
    ActionLabel({ label: '管理凭据', icon: 'key', textSize: 16, iconSize: 18 }).height(44)
  }
  @Builder private credentialMenu() {
    Menu() {
      ForEach(this.credentials, (item: CredentialInfo) => {
        MenuItem({ content: item.name + ' · ' + (item.kind === 'privateKey' ? item.algorithm : '密码') })
          .onClick(() => { this.selectMode(false); this.kind = item.kind; this.onSelectCredential(item); })
      }, (item: CredentialInfo) => item.id)
      if (this.allowCredentialManagement) {
        MenuItem(this.manageCredentialsLabel)
          .height(44).accessibilityText('导入、生成或管理凭据').onClick(this.onManageCredentials)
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
        Text(this.state.message).fontSize(13).lineHeight(20).fontColor($r('app.color.text_secondary'))
        if (this.state.phase === 'verify') {
          Text(this.state.previousFingerprint && this.state.previousFingerprint !== this.state.fingerprint ?
            '主机密钥发生变化。请先向管理员核对新指纹。' : '首次连接，请核对这台机器的主机指纹。')
            .fontSize(12).lineHeight(20).fontColor($r('app.color.warning_color')).width('100%')
          if (this.state.previousFingerprint && this.state.previousFingerprint !== this.state.fingerprint) {
            Text('原指纹：' + this.state.previousFingerprint).fontSize(11).fontFamily('monospace')
              .fontColor($r('app.color.text_muted')).wordBreak(WordBreak.BREAK_ALL).width('100%')
          }
          Text(this.state.keyType + '\n' + this.state.fingerprint).id('ssh-fingerprint').fontSize(12).fontFamily('monospace')
            .lineHeight(20).wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_primary'))
            .padding(10).backgroundColor($r('app.color.raised_background')).borderRadius(8).width('100%').copyOption(CopyOptions.InApp)
          Button('信任此指纹并继续', { type: ButtonType.Normal }).id('ssh-trust').width('100%').height(44)
            .fontSize(13).borderRadius(8).backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background')).onClick(this.onTrust)
        } else if (this.state.phase === 'auth' && !this.credentialBusy) {
          Row({ space: 8 }) {
            Button('已保存凭据', { type: ButtonType.Normal }).id('ssh-saved-auth').height(44).layoutWeight(1).fontSize(13)
              .backgroundColor(!this.manual ? $r('app.color.selected_background') : Color.Transparent)
              .fontColor($r('app.color.text_primary')).enabled(!this.credentialBusy).onClick(() => this.selectMode(false))
            Button('本次输入', { type: ButtonType.Normal }).id('ssh-manual-auth').height(44).layoutWeight(1).fontSize(13)
              .backgroundColor(this.manual ? $r('app.color.selected_background') : Color.Transparent)
              .fontColor($r('app.color.text_primary')).enabled(!this.credentialBusy).onClick(() => this.selectMode(true))
          }.width('100%')
          if (!this.manual) {
            if (this.credentials.length > 0) {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 8 }) {
                  Text(this.selectedCredential()?.name ?? (this.selectedId() ? '原凭据不可用，请重新选择' : '选择已保存凭据'))
                    .fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
                  WorkbenchIcon({ name: 'chevron-down', iconSize: 16 })
                }.width('100%')
              }.id('ssh-credential-select').height(44).width('100%').padding({ left: 12, right: 12 })
                .backgroundColor($r('app.color.raised_background')).enabled(!this.credentialBusy).bindMenu(this.credentialMenu)
              Text('仅用于本次连接，不修改连接的默认凭据。').fontSize(11).fontColor($r('app.color.text_muted'))
              Button({ type: ButtonType.Normal }) {
                ActionLabel({ label: '重试所选凭据', icon: 'refresh', color: $r('app.color.app_background'), textSize: 13 })
              }.id('ssh-use-saved').height(44).width('100%').accessibilityText('使用所选凭据重试 SSH 连接')
                .backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background'))
                .enabled(!this.credentialBusy && this.selectedCredential() !== undefined).onClick(this.onUseSaved)
            } else {
              Text('还没有已保存的密钥或密码。可以先添加，也可以仅在本次输入。').fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
            }
            if (this.allowCredentialManagement) {
            Button({ type: ButtonType.Normal }) {
              ActionLabel({ label: '管理凭据', icon: 'key', textSize: 13 })
            }.id('ssh-manage-credentials').height(44).width('100%').accessibilityText('导入、生成或管理凭据')
              .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).enabled(!this.credentialBusy).onClick(this.onManageCredentials)
            }
          } else {
          Row({ space: 8 }) {
            Button('密码', { type: ButtonType.Normal }).height(44).layoutWeight(1).fontSize(13).borderRadius(8)
              .backgroundColor(this.kind === 'password' ? $r('app.color.selected_background') : Color.Transparent)
              .fontColor($r('app.color.text_primary')).onClick(() => { this.kind = 'password'; this.secret = ''; this.passphrase = ''; })
            Button('私钥', { type: ButtonType.Normal }).height(44).layoutWeight(1).fontSize(13).borderRadius(8)
              .backgroundColor(this.kind === 'privateKey' ? $r('app.color.selected_background') : Color.Transparent)
              .fontColor($r('app.color.text_primary')).onClick(() => { this.kind = 'privateKey'; this.secret = ''; this.passphrase = ''; })
          }.width('100%')
          if (this.kind === 'password') {
            TextInput({ text: this.secret, placeholder: 'SSH 登录密码' }).id('ssh-password').type(InputType.Password)
              .height(44).fontSize(14).backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
              .onChange((value: string) => { this.secret = value; })
          } else {
            TextArea({ text: this.secret, placeholder: '粘贴完整的 OpenSSH / PEM 私钥' }).id('ssh-private-key').height(112)
              .fontSize(12).fontFamily('monospace').backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
              .onChange((value: string) => { this.secret = value; })
            TextInput({ text: this.passphrase, placeholder: '私钥口令（如有）' }).id('ssh-key-passphrase').type(InputType.Password)
              .height(44).fontSize(14).backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
              .onChange((value: string) => { this.passphrase = value; })
          }
          Text('凭据仅用于本次连接，不写入本机配置。').fontSize(11).fontColor($r('app.color.text_muted'))
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: this.authActionLabel, icon: 'link', color: $r('app.color.app_background'), textSize: 13 })
          }.id('ssh-authenticate').width('100%').height(44).accessibilityText(this.authActionLabel)
            .borderRadius(8).backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background'))
            .enabled(this.secret.length > 0).onClick(() => {
              this.onAuthenticate(this.kind, this.secret, this.passphrase); this.secret = ''; this.passphrase = '';
            })
          }
        } else if (this.credentialBusy || this.state.phase === 'connecting' || this.state.phase === 'authenticating') {
          LoadingProgress().width(28).height(28)
        } else {
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: this.state.phase === 'idle' ? '连接 SSH' : '重新连接',
              icon: this.state.phase === 'idle' ? 'link' : 'refresh', color: $r('app.color.app_background'), textSize: 13 })
          }.id('ssh-connect').accessibilityText(this.state.phase === 'idle' ? '连接 SSH' : '重新连接 SSH')
            .width('100%').height(44).borderRadius(8).backgroundColor($r('app.color.text_primary'))
            .fontColor($r('app.color.app_background')).onClick(this.onConnect)
        }
        if (this.state.phase === 'verify' || this.state.phase === 'auth' || this.state.phase === 'connecting' || this.state.phase === 'authenticating') {
          Button('取消连接', { type: ButtonType.Normal }).id('ssh-cancel').height(44).fontSize(12).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.text_secondary')).onClick(this.onCancel)
        }
      }.width('100%').constraintSize({ maxWidth: 440 }).padding(20).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
  }
}
