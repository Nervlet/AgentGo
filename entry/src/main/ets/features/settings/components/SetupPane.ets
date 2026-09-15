import { AppBrand } from '../../../shared/components/AppBrand';
import { RemoteDirectoryPicker } from '../../projects/components/RemoteDirectoryPicker';
import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { SetupDraft, emptySetup, directoryProjectName } from '../../../core/workspace/Onboarding';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';

@Component
export struct SetupPane {
  @StorageProp('appAccentColor') private appAccent: string = '#355ADB';
  @StorageProp('appAccentContent') private appAccentContent: string = '#FFFFFF';
  @Prop @Watch('onDraftChanged') draft: SetupDraft = emptySetup();
  @Prop @Watch('closeDirectoryPicker') directoryBackRequest: number = 0;
  onDirectoryState: (open: boolean) => void = (_open: boolean): void => {};
  @State private directoryPickerOpen: boolean = false;
  @State private pickedDirectory: string = '';
  @Prop hosts: HostProfile[] = [];
  @Prop viewportWidth: number = 700;
  @Prop error: string = '';
  @Prop credentials: CredentialInfo[] = [];
  @Prop selectedCredentialId: string = '';
  onChange: (field: string, value: string) => void = (_field: string, _value: string): void => {};
  onHost: (id: string) => void = (_id: string): void => {};
  onCredential: (id: string) => void = (_id: string): void => {};
  onNext: () => void = (): void => {};
  onBack: () => void = (): void => {};
  onLater: () => void = (): void => {};
  private pageScroller: Scroller = new Scroller();
  private lastStep: number = 1;

  aboutToAppear(): void { this.lastStep = this.draft.step; }
  private onDraftChanged(): void {
    if (this.lastStep !== this.draft.step) {
      this.closeDirectoryPicker(); this.lastStep = this.draft.step;
      this.pageScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    }
  }
  aboutToDisappear(): void { this.onDirectoryState(false); }
  private closeDirectoryPicker(): void { this.directoryPickerOpen = false; this.pickedDirectory = ''; this.onDirectoryState(false); }
  private openDirectoryPicker(): void {
    this.getUIContext().getFocusController().clearFocus();
    this.pickedDirectory = ''; this.directoryPickerOpen = true; this.onDirectoryState(true);
  }
  private useDirectory(): void { if (!this.pickedDirectory) return; this.onChange('directory', this.pickedDirectory); this.closeDirectoryPicker(); }
  private wide(): boolean { return this.viewportWidth >= 600; }
  private sidebarWidth(): number { return this.wide() ? Math.max(176, Math.min(208, Math.round(this.viewportWidth * 0.23))) : 0; }
  private contentWidth(): number { return Math.min(680, this.viewportWidth - this.sidebarWidth()); }
  private availableHosts(): HostProfile[] { return this.hosts.filter((host: HostProfile) => !host.removed); }
  private hostName(): string {
    return this.hosts.find((host: HostProfile) => host.id === this.draft.hostId)?.name ?? this.draft.hostname;
  }
  private credentialName(): string {
    if (!this.selectedCredentialId) return '连接时输入密码或私钥';
    return this.credentials.find((credential: CredentialInfo) => credential.id === this.selectedCredentialId)?.name ?? '凭据不可用，请重新选择';
  }
  @Builder private credentialMenu() {
    Menu() {
      MenuItem({ content: '连接时输入密码或私钥' }).onClick(() => this.onCredential(''))
      ForEach(this.credentials, (credential: CredentialInfo) => {
        MenuItem({ content: credential.name + ' · ' + (credential.kind === 'privateKey' ? credential.algorithm : '密码') })
          .onClick(() => this.onCredential(credential.id))
      }, (credential: CredentialInfo) => credential.id)
    }
  }
  @Builder private input(label: string, field: string, value: string, placeholder: string) {
    Column({ space: 6 }) {
      Text(label).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      TextInput({ text: value, placeholder }).id('setup-' + field).height(46).fontSize(15).borderRadius(8)
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted'))
        .backgroundColor($r('app.color.raised_background'))
        .type(field === 'port' ? InputType.Number : InputType.Normal)
        .onChange((text: string): void => this.onChange(field, text))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private stepLabel(number: number, title: string) {
    Row({ space: 8 }) {
      Text(number.toString()).fontSize(11).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
        .width(22).height(22).borderRadius(11)
        .backgroundColor(this.draft.step === number ? $r('app.color.text_primary') : $r('app.color.raised_background'))
        .fontColor(this.draft.step === number ? $r('app.color.app_background') : $r('app.color.text_secondary'))
      Text(title).fontSize(12).fontColor(this.draft.step === number ? $r('app.color.text_primary') : $r('app.color.text_muted'))
    }.constraintSize({ minHeight: 36 })
  }
  @Builder private sidebar() {
    Stack() {
      SafeAreaPaint({ coverTop: false })
      Scroll() {
        Column({ space: 12 }) {
          Text('开始远程工作').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
          this.stepLabel(1, '连接与验证')
          this.stepLabel(2, '绑定项目（可选）')
          Divider().color($r('app.color.divider_color'))
          Text(this.draft.step > 1 ? '已连接的机器' : '连接信息').fontSize(11).fontColor($r('app.color.text_muted')).width('100%')
          Text(this.hostName() || '尚未填写机器').fontSize(13).fontColor($r('app.color.text_primary'))
            .width('100%').wordBreak(WordBreak.BREAK_ALL)
          if (this.draft.username) Text(this.draft.username + '@' + this.draft.hostname + ':' + this.draft.port)
            .fontSize(11).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
          Text('先连接 SSH，就能使用终端。项目用于整理机器与工作目录，可以稍后设置。')
            .fontSize(12).lineHeight(20).fontColor($r('app.color.text_secondary')).width('100%')
        }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
      }.id('setup-sidebar').width(this.sidebarWidth()).height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
        .backgroundColor($r('app.color.panel_background')).border({ width: { right: 1 }, color: $r('app.color.divider_color') })
    }.width(this.sidebarWidth()).height('100%')
  }
  @Builder private machine() {
    Column({ space: 14 }) {
      AppBrand({ iconSize: 40, textSize: 20, subtitle: 'SSH 连接与远程 Agent' })
        .id('setup-brand').padding({ bottom: 4 })
      Text('准备在哪台机器上工作？').fontSize(22).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text('填写地址和登录用户名，接下来验证主机指纹并登录。')
        .fontSize(13).lineHeight(21).fontColor($r('app.color.text_secondary'))
      if (this.availableHosts().length > 0) {
        ForEach(this.availableHosts(), (host: HostProfile) => {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 9 }) {
              WorkbenchIcon({ name: 'server', iconSize: 18 })
              Column({ space: 4 }) {
                Text(host.name).fontSize(13).fontColor($r('app.color.text_primary'))
                Text(host.username + '@' + host.hostname + ':' + host.port).fontSize(11).fontColor($r('app.color.text_secondary'))
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              if (this.draft.hostId === host.id) WorkbenchIcon({ name: 'check', iconSize: 17 })
            }.width('100%').padding(12)
          }.id('setup-select-' + host.id).width('100%').constraintSize({ minHeight: 60 }).padding(0).borderRadius(8)
            .backgroundColor(this.draft.hostId === host.id ? $r('app.color.selected_background') : $r('app.color.raised_background'))
            .onClick((): void => this.onHost(host.id))
        }, (host: HostProfile) => host.id)
        if (this.draft.hostId) {
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: '添加机器', icon: 'plus', color: $r('app.color.text_secondary') })
          }.id('setup-another-host').height(44).fontSize(13).padding(0)
            .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary')).onClick((): void => this.onHost(''))
        }
      }
      if (!this.draft.hostId) {
        this.input('主机地址', 'hostname', this.draft.hostname, '例如 192.168.1.10 或 dev.example.com')
        Row({ space: 12 }) {
          Column() { this.input('登录用户名', 'username', this.draft.username, '例如 dev') }.layoutWeight(1)
          Column() { this.input('端口', 'port', this.draft.port, '22') }.width(90)
        }.width('100%')
      }
      Column({ space: 6 }) {
        Text('登录凭据（可选）').fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            Text(this.credentialName()).fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
              .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            WorkbenchIcon({ name: 'chevron-down', iconSize: 16 })
          }.width('100%')
        }.id('setup-credential-select').width('100%').height(46).padding({ left: 12, right: 12 }).borderRadius(8)
          .backgroundColor($r('app.color.raised_background')).bindMenu(this.credentialMenu)
      }.width('100%')
      Text('无需先创建项目。连接成功后可直接使用临时终端，或再绑定工作目录。')
        .fontSize(12).lineHeight(20).fontColor($r('app.color.text_muted'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private directory() {
    Column({ space: 14 }) {
      Text('连接成功后，绑定项目').fontSize(22).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Row({ space: 8 }) {
        WorkbenchIcon({ name: 'server', iconSize: 17 })
        Text(this.hostName() + ' · SSH 已验证').fontSize(12).fontColor($r('app.color.success_color'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      }.width('100%')
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          WorkbenchIcon({ name: 'folder', iconSize: 18 })
          Text(this.draft.directory || '选择远端文件夹').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          WorkbenchIcon({ name: 'chevron-right', iconSize: 15 })
        }.width('100%')
      }.id('setup-directory').width('100%').constraintSize({ minHeight: 46 }).padding(12).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).onClick(() => this.openDirectoryPicker())
      Text('项目绑定一个工作目录，之后的新会话和新终端都使用这里。更换目录请新建项目。')
        .fontSize(12).lineHeight(20).fontColor($r('app.color.text_secondary'))
      Row({ space: 10 }) {
        WorkbenchIcon({ name: 'folder', iconSize: 20 })
        Column({ space: 5 }) {
          Text(this.draft.directory.trim() ? directoryProjectName(this.draft.directory) : '项目名将取自目录')
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text('保存为项目，方便下次回到这个目录。项目名称可稍后修改。')
            .fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').padding(14).borderRadius(10).backgroundColor($r('app.color.raised_background'))
      Text('暂时不需要项目，也可以返回已连接的临时终端继续使用。').fontSize(12).lineHeight(20).fontColor($r('app.color.text_muted'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Column() {
      Row() {
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
          .id('setup-back').width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(this.directoryPickerOpen ? '返回绑定项目' : this.draft.step > 1 ? '返回临时终端' : '返回工作区').onClick(this.onBack)
        Text(this.directoryPickerOpen ? '选择工作目录' : this.draft.step > 1 ? '绑定项目' : '连接我的机器').fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
        Button(this.draft.step > 1 ? '稍后绑定' : '稍后继续', { type: ButtonType.Normal }).id('setup-later').height(44).fontSize(12)
          .padding({ left: 12, right: 12 }).backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary')).onClick(this.onLater)
      }.width('100%').height(44).border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
      Row() {
        if (this.wide()) this.sidebar()
        // A single form subtree and scroller survive fold and window-width changes.
        Column() {
          if (this.directoryPickerOpen) {
            Column() {
              ForEach(this.availableHosts().filter((host: HostProfile) => host.id === this.draft.hostId), (host: HostProfile) => {
                RemoteDirectoryPicker({ host, initialDirectory: this.draft.directory || '~', onSelection: (path: string) => { this.pickedDirectory = path; } }).layoutWeight(1)
              }, (host: HostProfile) => host.id)
              Button('使用此目录', { type: ButtonType.Normal }).id('setup-directory-use').height(44).width('100%').borderRadius(8)
                .backgroundColor(this.appAccent).fontColor(this.appAccentContent).enabled(!!this.pickedDirectory)
                .onClick(() => this.useDirectory())
            }.width('100%').height('100%').padding(12)
          } else {
          Scroll(this.pageScroller) {
            Column({ space: 20 }) {
              if (!this.wide()) {
                Row() {
                  this.stepLabel(1, '连接与验证')
                  Blank().layoutWeight(1)
                  this.stepLabel(2, '项目（可选）')
                }.width('100%')
              }
              if (this.draft.step === 1) this.machine()
              else this.directory()
              Column({ space: 8 }) {
                if (this.error) Text(this.error).id('setup-error').fontSize(12).lineHeight(18).fontColor($r('app.color.error_color')).width('100%')
                Button({ type: ButtonType.Normal }) {
                  ActionLabel({ label: this.draft.step === 1 ? '连接并验证' : '进入工作区',
                    icon: this.draft.step === 1 ? 'link' : 'folder', color: $r('app.color.app_background') })
                }
                  .id('setup-next').width('100%').height(46).fontSize(14).borderRadius(10)
                  .backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background')).onClick(this.onNext)
              }.width('100%')
            }.width(this.contentWidth()).padding({ left: 20, right: 20, top: 20, bottom: 20 }).alignItems(HorizontalAlign.Start)
          }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
          }
        }.id('setup-content').layoutWeight(1).height('100%')
      }.width('100%').layoutWeight(1)
    }.id('setup-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
