import { HostProfile } from '../model/HostProfile';
import { WorkbenchIcon } from './WorkbenchIcon';
@Component
export struct WelcomePane {
  @Prop viewportWidth: number = 700;
  @Prop hasProgress: boolean = false;
  @Prop hosts: HostProfile[] = [];
  @Prop progressLabel: string = '';
  @Prop canReturn: boolean = false;
  onConnect: () => void = (): void => {};
  onHost: (id: string) => void = (): void => {};
  onTasks: () => void = (): void => {};
  onReturn: () => void = (): void => {};
  build() {
    Column() {
      Row() {
        if (this.canReturn) {
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
            .width(44).height(44).padding(0).backgroundColor(Color.Transparent).onClick(this.onReturn)
        }
        Text('Nervlet').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'panel-left', iconSize: 18 }) }
          .id('welcome-tasks').width(44).height(44).padding(0).backgroundColor(Color.Transparent).onClick(this.onTasks)
      }.width('100%').height(44).padding({ left: this.canReturn ? 0 : 20, right: 4 })
      Scroll() {
        Column({ space: 18 }) {
          WorkbenchIcon({ name: 'terminal', iconSize: 28 })
          Text('连接远程机器，\n从手机打开终端').id('welcome-title').fontSize(26).lineHeight(36)
            .fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
          Text('SSH 加密连接 · 多终端会话 · 按项目组织目录').fontSize(13).lineHeight(21)
            .fontColor($r('app.color.text_secondary')).width('100%')
          if (this.hasProgress) Text(this.progressLabel).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
          Button(this.hasProgress ? '继续设置' : '添加 SSH 连接', { type: ButtonType.Normal }).id('welcome-connect')
            .height(46).width('100%').fontSize(14).borderRadius(10).backgroundColor($r('app.color.text_primary'))
            .fontColor($r('app.color.app_background')).onClick(this.onConnect)
          if (this.hosts.length > 0) {
            Text('已保存的机器').fontSize(12).fontColor($r('app.color.text_muted')).width('100%')
            ForEach(this.hosts, (host: HostProfile) => {
              Button({ type: ButtonType.Normal }) {
                Row({ space: 10 }) {
                  WorkbenchIcon({ name: 'server', iconSize: 19 })
                  Column({ space: 4 }) {
                    Text(host.name).fontSize(14).fontColor($r('app.color.text_primary'))
                    Text(host.username + '@' + host.hostname).fontSize(11).fontColor($r('app.color.text_secondary'))
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  WorkbenchIcon({ name: 'chevron-right', iconSize: 16 })
                }.width('100%').padding(14)
              }.id('welcome-host-' + host.id).width('100%').padding(0).borderRadius(10)
                .backgroundColor($r('app.color.raised_background')).onClick(() => this.onHost(host.id))
            }, (host: HostProfile) => host.id)
          }
          Text('首次连接时确认主机指纹，再输入密码或私钥。').fontSize(11).lineHeight(18)
            .fontColor($r('app.color.text_muted')).width('100%')
        }.width(Math.min(520, this.viewportWidth)).padding(28).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Center).scrollBar(BarState.Auto)
    }.id('welcome-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
