import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { FormField } from '../../../shared/components/FormField';
import { SettingsSection } from './SettingsSection';
import { SettingsSaveBar } from './SettingsSaveBar';
import { HostEditorState } from '../model/HostEditorState';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';

@Component
export struct HostEditor {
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
      horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, onChange: (next: string): void => { changed(next); this.hostEditor.keepDraft(); } })
  }


  @Builder
  private manageCredentialsMenuLabel() {
    ActionLabel({ label: '管理凭据', icon: 'key', textSize: 16, iconSize: 18 }).height(44)
  }


  @Builder
  private credentialMenu() {
    Menu() {
      MenuItem({ content: '每次连接时输入' }).onClick(() => { this.hostEditor.credentialId = ''; this.hostEditor.keepDraft(); })
      ForEach(this.credentials.filter((item: CredentialInfo) => item.kind === this.hostEditor.authentication), (item: CredentialInfo) => {
        MenuItem({ content: item.name }).onClick(() => { this.hostEditor.credentialId = item.id; this.hostEditor.keepDraft(); })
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
      Text('本机记录删除后无法恢复。密钥、密码、远程 Pi 会话和项目文件保留，远端任务继续执行。')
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


  @Builder private connectionFields() {
    Column({ space: 14 }) {
      this.field('名称', this.hostEditor.name, '例如 Mac mini', (value: string) => { this.hostEditor.name = value; })
      this.field('主机地址', this.hostEditor.address, 'IP 地址或域名', (value: string) => { this.hostEditor.address = value; })
      this.field('端口', this.hostEditor.port, '22', (value: string) => { this.hostEditor.port = value; })
      this.field('用户名', this.hostEditor.username, '例如 dev', (value: string) => { this.hostEditor.username = value; })
    }.width('100%')
  }
  @Builder private authenticationFields() {
    Column({ space: 12 }) {
      Row({ space: 8 }) {
        Button('SSH 密钥', { type: ButtonType.Normal }).height(44).fontSize(13).layoutWeight(1).borderRadius(10)
          .fontColor($r('app.color.text_primary')).backgroundColor(this.hostEditor.authentication === 'privateKey' ? $r('app.color.selected_background') : $r('app.color.raised_background'))
          .onClick(() => { this.hostEditor.chooseAuthentication('privateKey'); })
        Button('密码', { type: ButtonType.Normal }).height(44).fontSize(13).layoutWeight(1).borderRadius(10)
          .fontColor($r('app.color.text_primary')).backgroundColor(this.hostEditor.authentication === 'password' ? $r('app.color.selected_background') : $r('app.color.raised_background'))
          .onClick(() => { this.hostEditor.chooseAuthentication('password'); })
      }.width('100%')
      Text('登录凭据').fontSize(12).fontColor($r('app.color.text_secondary'))
      Button({ type: ButtonType.Normal }) {
        Row() {
          Text(this.hostEditor.credentialId ? (this.credentials.find((item: CredentialInfo) => item.id === this.hostEditor.credentialId)?.name ?? '凭据不可用，请重新选择') : '每次连接时输入')
            .fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
          WorkbenchIcon({ name: 'chevron-down', iconSize: 16 })
        }.width('100%')
      }.id('host-credential-select').height(44).width('100%').padding({ left: 12, right: 12 }).borderRadius(10)
        .backgroundColor($r('app.color.raised_background')).bindMenu(this.credentialMenu)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private hostForm() {
    Column({ space: ComponentMetrics.spaceXl }) {
      SettingsSection({ title: '连接', body: () => { this.connectionFields(); } })
      SettingsSection({ title: '认证', body: () => { this.authenticationFields(); } })
      if (this.hostEditor.error) Text(this.hostEditor.error).fontSize(12).lineHeight(18).fontColor($r('app.color.error_color'))
      SettingsSaveBar({ actionId: 'host-save', label: '保存', status: this.hostEditor.dirty() ? '草稿自动保留，保存后生效' : this.hostEditor.id ? '已保存' : '',
        actionEnabled: !this.hostEditor.deleteBusy, onSave: () => this.onSave() })
      Button({ type: ButtonType.Normal }) {
        ActionLabel({ label: '连接并打开终端', icon: 'terminal', color: $r('app.color.text_secondary'), textSize: 13 })
      }.accessibilityText('连接并打开终端').id('host-test').height(44).padding({ left: 12, right: 12 }).borderRadius(10)
        .backgroundColor(Color.Transparent).onClick(() => this.onTest())
    }.padding({ left: 20, right: 20, bottom: 20 }).width('100%').alignItems(HorizontalAlign.Start)
  }


  build() {
    Column() {
      if (this.hostEditor.deleteConfirm) this.hostRemovalConfirmation()
      else this.hostForm()
    }.width('100%')
  }
}
