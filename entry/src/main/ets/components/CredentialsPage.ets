import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { inputMethod } from '@kit.IMEKit';
import { CredentialInfo, CredentialSecret } from '../model/Credential';
import { HostProfile } from '../model/HostProfile';
import { CredentialRuntime } from '../service/credentials/CredentialRuntime';
import { SshKeyService } from '../service/credentials/SshKeyService';
import { WorkbenchIcon } from './WorkbenchIcon';

@Component
export struct CredentialsPage {
  @Prop hosts: HostProfile[] = [];
  @Prop viewportWidth: number = 700;
  @Prop rootBackVisible: boolean = true;
  @Prop @Watch('onBackRequest') backRequest: number = 0;
  onClose: () => void = (): void => {};
  onChanged: () => void = (): void => {};
  onDeleted: (id: string) => void = (_id: string): void => {};
  @State private items: CredentialInfo[] = [];
  @State private page: string = 'list';
  @State private selectedId: string = '';
  @State private name: string = '';
  @State private secret: string = '';
  @State private passphrase: string = '';
  @State private error: string = '';
  @State private notice: string = '';
  @State private busy: boolean = false;
  @State private unlocked: boolean = false;
  @State private deleting: boolean = false;
  @State private updating: boolean = false;
  private active: boolean = true;
  private lockTimer: number = -1;
  @StorageProp('workbenchForeground') @Watch('foregroundChanged') private foreground: boolean = true;
  aboutToAppear(): void {
    this.active = true; this.refresh();
    this.lockTimer = setInterval(() => { this.unlocked = CredentialRuntime.vault().isUnlocked(); }, 1000);
  }
  aboutToDisappear(): void { this.active = false; this.clearSecrets(); if (this.lockTimer !== -1) clearInterval(this.lockTimer); }
  private onBackRequest(): void { this.back(); }
  private foregroundChanged(): void {
    this.unlocked = CredentialRuntime.vault().isUnlocked();
    if (!this.foreground) this.clearSecrets();
  }
  private clearSecrets(): void { this.secret = ''; this.passphrase = ''; }
  private dismissKeyboard(): void {
    try { this.getUIContext().getFocusController().clearFocus(); inputMethod.getController().stopInputSession().catch(() => {}); } catch (_) {}
  }
  private async refresh(): Promise<void> {
    try { this.items = await CredentialRuntime.vault().list(); this.unlocked = CredentialRuntime.vault().isUnlocked(); }
    catch (_) { this.error = '凭据库暂时无法读取，请检查应用存储'; }
  }
  private selected(): CredentialInfo | undefined { return this.items.find((item: CredentialInfo) => item.id === this.selectedId); }
  private references(): HostProfile[] { return this.hosts.filter((host: HostProfile) => host.credentialId === this.selectedId); }
  private back(): void {
    if (this.busy) return;
    this.dismissKeyboard();
    this.clearSecrets(); this.error = ''; this.notice = ''; this.deleting = false; this.updating = false;
    if (this.page === 'list') this.onClose(); else { this.page = 'list'; this.selectedId = ''; }
  }
  private title(): string {
    if (this.page === 'generate') return '生成 SSH 密钥';
    if (this.page === 'import') return '导入 SSH 密钥';
    if (this.page === 'password') return '添加登录密码';
    if (this.page === 'detail') return this.selected()?.kind === 'privateKey' ? '密钥详情' : '密码详情';
    return '密钥与密码';
  }
  private open(page: string): void {
    this.clearSecrets(); this.name = ''; this.selectedId = ''; this.error = ''; this.notice = ''; this.page = page;
  }
  private detail(item: CredentialInfo): void {
    this.clearSecrets(); this.name = item.name; this.selectedId = item.id; this.error = ''; this.notice = '';
    this.deleting = false; this.updating = false; this.page = 'detail';
  }
  private async unlock(): Promise<void> {
    this.busy = true; this.error = '';
    try { await CredentialRuntime.vault().unlock(); this.unlocked = true; }
    catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; }
  }
  private async chooseFile(): Promise<void> {
    this.error = '';
    try {
      const text = await SshKeyService.chooseFile(this.getUIContext().getHostContext() as common.UIAbilityContext);
      if (text && this.active) this.secret = text;
    } catch (error) { this.error = (error as Error).message; }
  }
  private async saveNew(): Promise<void> {
    if (!this.name.trim()) { this.error = '请给这份凭据起个名称'; return; }
    if (this.page !== 'generate' && !this.secret) { this.error = '请填写凭据内容'; return; }
    this.busy = true; this.error = '';
    // Capture before the system authentication widget temporarily backgrounds the page.
    const name = this.name.trim(); const mode = this.page;
    let secret = this.secret.trim(); let passphrase = this.passphrase;
    if (mode === 'password') secret = this.secret;
    this.dismissKeyboard();
    this.clearSecrets();
    try {
      await CredentialRuntime.vault().unlock();
      if (!this.active) return;
      const info: CredentialInfo = { id: CredentialRuntime.newId(), name,
        kind: mode === 'password' ? 'password' : 'privateKey', algorithm: '', fingerprint: '', publicKey: '', encryptedKey: false, createdAt: Date.now() };
      if (mode !== 'password') {
        const key = mode === 'generate' ? await SshKeyService.generate() : await SshKeyService.inspect(secret, passphrase);
        info.algorithm = key.algorithm; info.fingerprint = key.fingerprint; info.publicKey = key.publicKey; info.encryptedKey = key.encrypted;
        if (mode === 'generate') { secret = key.privateKey; key.privateKey = ''; passphrase = ''; }
      }
      await CredentialRuntime.vault().save(info, { kind: info.kind, secret, passphrase });
      await this.refresh(); this.onChanged(); this.detail(info);
      this.notice = mode === 'generate' ? '密钥已生成并安全保存。将下面的公钥添加到远程机器后即可使用。' : '凭据已安全保存，可在 SSH 连接中选择。';
    } catch (error) { this.error = (error as Error).message; }
    finally { secret = ''; passphrase = ''; this.busy = false; }
  }
  private async saveDetail(): Promise<void> {
    const info = this.selected(); if (!info) return;
    const name = this.name.trim(); let replacement = this.secret; let phrase = this.passphrase;
    if (!name) { this.error = '请输入凭据名称'; return; }
    if (this.updating && info.kind === 'password' && !replacement) { this.error = '请输入新密码'; return; }
    this.busy = true; this.error = ''; this.clearSecrets();
    this.dismissKeyboard();
    try {
      if (this.updating) {
        let value: CredentialSecret;
        if (info.kind === 'password') value = { kind: 'password', secret: replacement, passphrase: '' };
        else {
          value = await CredentialRuntime.vault().read(info.id, info.kind, true); value.passphrase = phrase;
          await SshKeyService.inspect(value.secret, phrase);
        }
        try { await CredentialRuntime.vault().save({ id: info.id, name, kind: info.kind, algorithm: info.algorithm,
          fingerprint: info.fingerprint, publicKey: info.publicKey, encryptedKey: info.encryptedKey, createdAt: info.createdAt }, value); }
        finally { value.secret = ''; value.passphrase = ''; }
      } else await CredentialRuntime.vault().rename(info.id, name);
      await this.refresh(); this.onChanged(); this.updating = false; this.notice = '已保存';
    } catch (error) { this.error = (error as Error).message; }
    finally { replacement = ''; phrase = ''; this.busy = false; }
  }
  private async remove(): Promise<void> {
    this.busy = true; this.error = '';
    try {
      const id = this.selectedId; await CredentialRuntime.vault().remove(id); this.onDeleted(id);
      await this.refresh(); this.onChanged(); this.page = 'list'; this.selectedId = ''; this.deleting = false;
    } catch (error) { this.error = (error as Error).message; }
    finally { this.busy = false; }
  }
  private async copyPublic(): Promise<void> {
    const key = this.selected()?.publicKey; if (!key) return;
    try { await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, key)); this.notice = '公钥已复制'; }
    catch (_) { this.error = '公钥复制失败'; }
  }
  @Builder private action(id: string, label: string, action: () => void) {
    Button(label, { type: ButtonType.Normal }).id(id).height(44).width('100%').fontSize(14).borderRadius(8)
      .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).enabled(!this.busy).onClick(action)
  }
  @Builder private nameField() {
    Text('名称').fontSize(12).fontColor($r('app.color.text_secondary'))
    TextInput({ text: this.name, placeholder: '例如 Mac mini 登录密钥' }).id('credential-name').height(44).maxLength(80)
      .fontSize(14).backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
      .onChange((value: string) => { this.name = value; })
  }
  @Builder private list() {
    Row() {
      Text(this.unlocked ? '已解锁 · 5 分钟内可复用' : '凭据库已锁定').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Button(this.unlocked ? '立即锁定' : '解锁', { type: ButtonType.Normal }).id('vault-lock-toggle').height(44).fontSize(12)
        .backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary')).enabled(!this.busy)
        .onClick(() => { if (CredentialRuntime.vault().isUnlocked()) { CredentialRuntime.vault().lock(); this.unlocked = false; } else this.unlock(); })
    }.width('100%')
    if (!this.items.length) {
      Text('保存一次，连接时直接使用').fontSize(19).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text('密钥和密码在这台设备上加密保存，通过系统身份验证后使用。').fontSize(13).lineHeight(20).fontColor($r('app.color.text_secondary'))
    }
    this.action('credential-generate', '生成 SSH 密钥', () => this.open('generate'))
    this.action('credential-import', '导入已有私钥', () => this.open('import'))
    this.action('credential-add-password', '添加登录密码', () => this.open('password'))
    ForEach(this.items, (item: CredentialInfo) => {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
          WorkbenchIcon({ name: 'shield', iconSize: 20 })
          Column({ space: 4 }) {
            Text(item.name).fontSize(14).fontColor($r('app.color.text_primary')).width('100%').maxLines(1)
            Text(item.kind === 'password' ? '登录密码' : item.algorithm + ' · ' + item.fingerprint.slice(0, 22) + '…')
              .fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          WorkbenchIcon({ name: 'chevron-right', iconSize: 16 })
        }.padding(12).width('100%')
      }.id('credential-item-' + item.id).width('100%').padding(0).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).onClick(() => this.detail(item))
    }, (item: CredentialInfo) => item.id)
    Text('锁定凭据库不会断开已建立的 SSH 连接。离开 App 超过 30 秒后，需重新验证身份。')
      .fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
  }
  @Builder private editor() {
    this.nameField()
    if (this.page === 'generate') {
      Text('Ed25519').fontSize(14).fontColor($r('app.color.text_primary'))
      Text('在手机上生成新的 SSH 密钥。私钥加密保存在本机，生成后可复制公钥。').fontSize(13).lineHeight(20).fontColor($r('app.color.text_secondary'))
    } else if (this.page === 'import') {
      this.action('credential-choose-file', '选择私钥文件', () => this.chooseFile())
      TextArea({ text: this.secret, placeholder: '也可以粘贴完整的 OpenSSH / PEM 私钥' }).id('credential-private-key').height(136)
        .fontSize(12).fontFamily('monospace').maxLength(65536).backgroundColor($r('app.color.raised_background'))
        .fontColor($r('app.color.text_primary')).onChange((value: string) => { this.secret = value; })
      TextInput({ text: this.passphrase, placeholder: '私钥口令（如有）' }).id('credential-passphrase').height(44).type(InputType.Password)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).onChange((value: string) => { this.passphrase = value; })
      Text('支持 Ed25519、RSA。加密 OpenSSH 私钥的口令将在 SSH 连接时验证。').fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
    } else {
      TextInput({ text: this.secret, placeholder: 'SSH 登录密码' }).id('credential-password').height(44).type(InputType.Password)
        .maxLength(4096).backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).onChange((value: string) => { this.secret = value; })
    }
    this.action('credential-save-new', this.page === 'generate' ? '生成并安全保存' : '安全保存', () => this.saveNew())
  }
  @Builder private details() {
    this.nameField()
    if (this.selected()?.kind === 'privateKey') {
      Text(this.selected()?.algorithm ?? '').fontSize(13).fontColor($r('app.color.text_primary'))
      Text(this.selected()?.fingerprint ?? '').id('credential-fingerprint').fontSize(12).fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL).fontColor($r('app.color.text_secondary'))
      Text('公钥').fontSize(12).fontColor($r('app.color.text_secondary'))
      Text(this.selected()?.publicKey ?? '').id('credential-public-key').fontSize(11).fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL)
        .padding(12).width('100%').backgroundColor($r('app.color.raised_background')).borderRadius(8).fontColor($r('app.color.text_primary'))
      this.action('credential-copy-public', '复制公钥', () => this.copyPublic())
      Text('将公钥添加到远程账户的 ~/.ssh/authorized_keys，然后在 SSH 连接中选择这把密钥。').fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
    }
    if (this.selected()?.kind === 'password' || this.selected()?.encryptedKey) {
      this.action('credential-update-secret', this.selected()?.kind === 'password' ? '更新保存的密码' : '更新私钥口令', () => { this.updating = !this.updating; this.clearSecrets(); })
      if (this.updating) {
        TextInput({ text: this.selected()?.kind === 'password' ? this.secret : this.passphrase, placeholder: '输入新的密码或口令' })
          .id('credential-replacement').height(44).type(InputType.Password).maxLength(4096)
          .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
          .onChange((value: string) => { if (this.selected()?.kind === 'password') this.secret = value; else this.passphrase = value; })
      }
    }
    this.action('credential-save-detail', '保存修改', () => this.saveDetail())
    Text('关联连接 · ' + this.references().length).fontSize(12).fontColor($r('app.color.text_secondary'))
    ForEach(this.references(), (host: HostProfile) => {
      Text(host.name + ' · ' + host.username + '@' + host.hostname).fontSize(12).fontColor($r('app.color.text_primary'))
    }, (host: HostProfile) => host.id)
    if (!this.references().length) Text('尚未绑定，可在 SSH 连接的认证设置中选择。').fontSize(12).fontColor($r('app.color.text_muted'))
    this.action('credential-delete', '删除本机凭据', () => { this.deleting = !this.deleting; })
    if (this.deleting) {
      Text('将删除本机保存的凭据，并解除 ' + this.references().length + ' 个连接的绑定。远程机器上的公钥和已连接的终端保持不变。')
        .fontSize(12).lineHeight(19).fontColor($r('app.color.warning_color'))
      this.action('credential-delete-confirm', '确认删除', () => this.remove())
    }
  }
  build() {
    Column() {
      Row() {
        if (this.rootBackVisible || this.page !== 'list') {
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
            .id('credentials-back').width(44).height(44).padding(0).backgroundColor(Color.Transparent).enabled(!this.busy).onClick(() => this.back())
        }
        Text(this.title()).fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
          .padding({ left: this.rootBackVisible || this.page !== 'list' ? 0 : 16 })
      }.height(44).width('100%').border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
      Scroll() {
        Column({ space: 12 }) {
          if (this.page === 'list') this.list()
          else if (this.page === 'detail') this.details()
          else this.editor()
          if (this.busy) LoadingProgress().width(24).height(24)
          if (this.error) Text(this.error).id('credential-error').fontSize(12).lineHeight(19).fontColor($r('app.color.error_color'))
          if (this.notice) Text(this.notice).id('credential-notice').fontSize(12).lineHeight(19).fontColor($r('app.color.success_color'))
        }.padding(16).width(Math.min(680, this.viewportWidth)).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.id('credentials-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
