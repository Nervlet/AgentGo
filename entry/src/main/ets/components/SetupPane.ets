import { HostProfile } from '../model/HostProfile';
import { SetupDraft, emptySetup, directoryProjectName } from '../model/Onboarding';
import { WorkbenchIcon } from './WorkbenchIcon';

@Component
export struct SetupPane {
  @Prop draft: SetupDraft = emptySetup();
  @Prop hosts: HostProfile[] = [];
  @Prop viewportWidth: number = 700;
  @Prop error: string = '';
  onChange: (field: string, value: string) => void = (_field: string, _value: string): void => {};
  onHost: (id: string) => void = (_id: string): void => {};
  onNext: () => void = (): void => {};
  onBack: () => void = (): void => {};
  onLater: () => void = (): void => {};
  private pageScroller: Scroller = new Scroller();

  private hostName(): string {
    return this.hosts.find((host: HostProfile) => host.id === this.draft.hostId)?.name ?? this.draft.hostname;
  }

  @Builder
  private input(label: string, field: string, value: string, placeholder: string) {
    Column({ space: 6 }) {
      Text(label).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      TextInput({ text: value, placeholder }).id('setup-' + field).height(46).fontSize(15).borderRadius(8)
        .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted'))
        .backgroundColor($r('app.color.raised_background'))
        .onChange((text: string): void => this.onChange(field, text))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private stepLabel(number: number, title: string) {
    Row({ space: 6 }) {
      Text(number.toString()).fontSize(11).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
        .width(22).height(22).borderRadius(11)
        .backgroundColor(this.draft.step === number ? $r('app.color.text_primary') : $r('app.color.raised_background'))
        .fontColor(this.draft.step === number ? $r('app.color.app_background') : $r('app.color.text_secondary'))
      Text(title).fontSize(12).fontColor(this.draft.step === number ? $r('app.color.text_primary') : $r('app.color.text_muted'))
    }
  }

  @Builder
  private machine() {
    Column({ space: 14 }) {
      Text('准备在哪台机器上工作？').fontSize(22).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text('填写远程机器的地址和登录用户名。凭据会在打开终端时填写。')
        .fontSize(13).lineHeight(21).fontColor($r('app.color.text_secondary'))
      if (this.hosts.length > 0) {
        ForEach(this.hosts, (host: HostProfile) => {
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
          Button('添加另一台机器', { type: ButtonType.Normal }).id('setup-another-host').height(44).fontSize(13).padding(0)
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
      Text('先保存机器信息，打开终端时确认主机指纹并认证。')
        .fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private directory() {
    Column({ space: 14 }) {
      Text('从哪个目录开始？').fontSize(22).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Row({ space: 8 }) {
        WorkbenchIcon({ name: 'server', iconSize: 17 })
        Text(this.hostName() + ' · 配置已保存').fontSize(12).fontColor($r('app.color.text_secondary'))
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      }.width('100%')
      this.input('远程项目目录', 'directory', this.draft.directory, '例如 ~/projects/my-app')
      Text('填写远程绝对路径或 ~/ 路径，连接后终端会切换到这个目录。')
        .fontSize(12).lineHeight(20).fontColor($r('app.color.text_secondary'))
      Row({ space: 10 }) {
        WorkbenchIcon({ name: 'folder', iconSize: 20 })
        Column({ space: 5 }) {
          Text(this.draft.directory.trim() ? directoryProjectName(this.draft.directory) : '项目名将取自目录')
            .fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text('自动创建项目。名称和其他运行位置可稍后修改。')
            .fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').padding(14).borderRadius(10).backgroundColor($r('app.color.raised_background'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      Row() {
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
          .id('setup-back').width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(this.draft.step > 1 ? '返回上一步' : '返回开始页').onClick(this.onBack)
        Text('连接我的机器').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Button('稍后继续', { type: ButtonType.Normal }).id('setup-later').height(44).fontSize(12).padding({ left: 12, right: 12 })
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary')).onClick(this.onLater)
      }.width('100%').height(44).border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
      Scroll(this.pageScroller) {
        Column({ space: 24 }) {
          Row() {
            this.stepLabel(1, '机器')
            Blank().layoutWeight(1)
            this.stepLabel(2, '目录')
          }.width('100%')
          if (this.draft.step === 1) this.machine()
          else this.directory()
          Column({ space: 8 }) {
            if (this.error) Text(this.error).id('setup-error').fontSize(12).lineHeight(18).fontColor($r('app.color.error_color')).width('100%')
            Button(this.draft.step === 1 ? '保存配置，选择目录' : '打开 SSH 终端', { type: ButtonType.Normal })
              .id('setup-next').width('100%').height(46).fontSize(14).borderRadius(10)
              .backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background'))
              .onClick((): void => { this.onNext(); this.pageScroller.scrollTo({ xOffset: 0, yOffset: 0 }); })
          }.width('100%')
        }.width(Math.min(520, this.viewportWidth)).padding({ left: 24, right: 24, top: 24, bottom: 20 })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
    }.id('setup-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
