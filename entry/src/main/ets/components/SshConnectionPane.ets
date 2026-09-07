import { HostProfile } from '../model/HostProfile';
import { TerminalState } from '../service/ssh/SshSessionManager';
import { WorkbenchIcon } from './WorkbenchIcon';
@Component
export struct SshConnectionPane {
  @Prop host: HostProfile;
  @Prop state: TerminalState;
  onConnect: () => void = (): void => {};
  onCancel: () => void = (): void => {};
  onTrust: () => void = (): void => {};
  onAuthenticate: (kind: string, secret: string, passphrase: string) => void = (): void => {};
  onUseSaved: () => void = (): void => {};
  @State private manual: boolean = false;
  @State private kind: string = 'password';
  @State private secret: string = '';
  @State private passphrase: string = '';
  aboutToAppear(): void { this.kind = this.host.authentication; }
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
        } else if (this.state.phase === 'auth') {
          if (this.host.credentialId) {
            Button('解锁并使用已保存凭据', { type: ButtonType.Normal }).id('ssh-use-saved').height(44).width('100%')
              .fontSize(13).backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).onClick(this.onUseSaved)
            Button(this.manual ? '收起本次输入' : '改用本次输入', { type: ButtonType.Normal }).id('ssh-manual-auth').height(44)
              .fontSize(12).backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
              .onClick(() => { this.manual = !this.manual; this.secret = ''; this.passphrase = ''; })
          }
          if (!this.host.credentialId || this.manual) {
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
          Button('认证并打开终端', { type: ButtonType.Normal }).id('ssh-authenticate').width('100%').height(44)
            .fontSize(13).borderRadius(8).backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background'))
            .enabled(this.secret.length > 0).onClick(() => {
              this.onAuthenticate(this.kind, this.secret, this.passphrase); this.secret = ''; this.passphrase = '';
            })
          }
        } else if (this.state.phase === 'connecting' || this.state.phase === 'authenticating') {
          LoadingProgress().width(28).height(28)
        } else {
          Button(this.state.phase === 'idle' ? '连接 SSH' : '重新连接', { type: ButtonType.Normal }).id('ssh-connect')
            .width('100%').height(44).fontSize(13).borderRadius(8).backgroundColor($r('app.color.text_primary'))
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
