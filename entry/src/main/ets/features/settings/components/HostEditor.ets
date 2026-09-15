import { HostEditorState } from '../model/HostEditorState';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';

@Component
export struct HostEditor {
  @StorageProp('appAccentColor') private appAccent: string = '#355ADB';
  @StorageProp('appAccentContent') private appAccentContent: string = '#FFFFFF';
  @ObjectLink hostEditor: HostEditorState;
  @Prop credentials: CredentialInfo[] = [];
  @Prop savedName: string = '';
  @Prop removalDescription: string = '';
  onManageCredentials: (kind: string) => void = (_kind: string): void => {};
  onTest: () => void = (): void => {};
  onSave: () => void = (): void => {};
  onDelete: () => void = (): void => {};

  @Builder
  private field(label: string, value: string, placeholder: string, changed: (value: string) => void) {
    Column({ space: 5 }) {
      Text(label).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      TextInput({ text: value, placeholder }).height(44).fontSize(16).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_muted')).onChange(changed)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }


  @Builder
  private manageCredentialsMenuLabel() {
    ActionLabel({ label: '管理凭据', icon: 'key', textSize: 16, iconSize: 18 }).height(44)
  }


  @Builder
  private credentialMenu() {
    Menu() {
      MenuItem({ content: '每次连接时输入' }).onClick(() => { this.hostEditor.credentialId = ''; })
      ForEach(this.credentials.filter((item: CredentialInfo) => item.kind === this.hostEditor.authentication), (item: CredentialInfo) => {
        MenuItem({ content: item.name }).onClick(() => { this.hostEditor.credentialId = item.id; })
      }, (item: CredentialInfo) => item.id)
      MenuItem(this.manageCredentialsMenuLabel).accessibilityText('管理密钥与密码').onClick(() => {
        this.onManageCredentials(this.hostEditor.authentication);
      })
    }
  }


  @Builder
  private hostRemovalConfirmation() {
    Column({ space: 16 }) {
      Text('删除「' + (this.savedName) + '」？')
        .fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text(this.removalDescription).id('host-delete-impact').fontSize(14).lineHeight(22).fontColor($r('app.color.text_primary'))
      Text('密钥、密码和远程文件会保留。使用其他机器请新建项目，原会话仍保留历史记录。')
        .fontSize(13).lineHeight(21).fontColor($r('app.color.text_secondary'))
      if (this.hostEditor.error) Text(this.hostEditor.error).fontSize(13).fontColor($r('app.color.error_color'))
      Row({ space: 12 }) {
        Button('取消', { type: ButtonType.Normal }).id('host-delete-cancel').height(44).layoutWeight(1).borderRadius(8)
          .fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.raised_background')).enabled(!this.hostEditor.deleteBusy)
          .onClick(() => { this.hostEditor.deleteConfirm = false; this.hostEditor.error = ''; })
        Button(this.hostEditor.deleteBusy ? '正在删除…' : '确认删除', { type: ButtonType.Normal }).id('host-delete-confirm')
          .height(44).layoutWeight(1).borderRadius(8).fontColor($r('app.color.error_color'))
          .backgroundColor($r('app.color.raised_background')).enabled(!this.hostEditor.deleteBusy).onClick(() => this.onDelete())
      }.width('100%')
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
  }


  @Builder
  private hostForm() {
    Column({ space: 12 }) {
      this.field('名称', this.hostEditor.name, '例如 Mac mini', (value: string) => { this.hostEditor.name = value; })
      this.field('主机地址', this.hostEditor.address, 'IP 地址或域名', (value: string) => { this.hostEditor.address = value; })
      this.field('用户名', this.hostEditor.username, '例如 dev', (value: string) => { this.hostEditor.username = value; })
      this.field('端口', this.hostEditor.port, '22', (value: string) => { this.hostEditor.port = value; })
      Text('认证方式').fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      Row({ space: 8 }) {
        Button('SSH 密钥', { type: ButtonType.Normal }).height(44).fontSize(13).layoutWeight(1)
          .fontColor($r('app.color.text_primary')).backgroundColor(this.hostEditor.authentication === 'privateKey' ? $r('app.color.selected_background') : $r('app.color.raised_background'))
          .onClick(() => { this.hostEditor.chooseAuthentication('privateKey'); })
        Button('密码', { type: ButtonType.Normal }).height(44).fontSize(13).layoutWeight(1)
          .fontColor($r('app.color.text_primary')).backgroundColor(this.hostEditor.authentication === 'password' ? $r('app.color.selected_background') : $r('app.color.raised_background'))
          .onClick(() => { this.hostEditor.chooseAuthentication('password'); })
      }
      Text('登录凭据').fontSize(12).fontColor($r('app.color.text_secondary'))
      Button({ type: ButtonType.Normal }) {
        Row() {
          Text(this.hostEditor.credentialId ? (this.credentials.find((item: CredentialInfo) => item.id === this.hostEditor.credentialId)?.name ?? '凭据不可用，请重新选择') : '每次连接时输入')
            .fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
          WorkbenchIcon({ name: 'chevron-down', iconSize: 16 })
        }.width('100%')
      }.id('host-credential-select').height(44).width('100%').padding({ left: 12, right: 12 }).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).bindMenu(this.credentialMenu)
      Text('连接验证主机指纹后使用所选凭据。凭据加密保存在本机，连接配置只记录绑定关系。')
        .fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
      if (this.hostEditor.error) Text(this.hostEditor.error).fontSize(12).fontColor($r('app.color.error_color'))
      Button({ type: ButtonType.Normal }) {
        ActionLabel({ label: '测试连接', icon: 'terminal', color: $r('app.color.text_primary'), textSize: 13 })
      }.accessibilityText('连接测试 · 打开终端').id('host-test').width('100%').height(44).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).onClick(() => this.onTest())
      Button('保存连接', { type: ButtonType.Normal }).id('host-save').width('100%').height(44).borderRadius(8)
        .backgroundColor(this.appAccent).fontColor(this.appAccentContent).onClick(() => this.onSave())
    }.padding(16).width('100%').alignItems(HorizontalAlign.Start)
  }


  build() {
    Column() {
      if (this.hostEditor.deleteConfirm) this.hostRemovalConfirmation()
      else this.hostForm()
    }.width('100%')
  }
}
