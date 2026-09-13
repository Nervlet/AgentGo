import { SafeAreaPaint } from './SafeAreaPaint';
import { SettingsCategory } from '../model/SettingsNavigation';
import { WorkbenchIcon } from './WorkbenchIcon';

@Component
export struct SettingsSidebar {
  @Prop selected: SettingsCategory = 'connections';
  @Prop hostCount: number = 0;
  @Prop credentialCount: number = 0;
  @Prop accountCount: number = 0;
  onSelect: (category: SettingsCategory) => void = (_category: SettingsCategory): void => {};
  onExit: () => void = (): void => {};

  @Builder private item(category: SettingsCategory, icon: string, label: string, count: number) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        WorkbenchIcon({ name: icon, iconSize: 18 })
        Text(label).fontSize(14).fontWeight(this.selected === category ? FontWeight.Medium : FontWeight.Regular)
          .fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1)
        if (count >= 0) Text(count.toString()).fontSize(11).fontColor($r('app.color.text_muted'))
      }.width('100%').padding({ left: 12, right: 12 })
    }.id('settings-nav-' + category).height(48).width('100%').padding(0).borderRadius(8)
      .backgroundColor(this.selected === category ? $r('app.color.selected_background') : Color.Transparent)
      .accessibilityText(label + (this.selected === category ? '，已选择' : ''))
      .onClick(() => this.onSelect(category))
  }

  build() {
    Stack() {
      SafeAreaPaint({ coverTop: true })
      Column() {
        Row() {
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
            .id('settings-exit').width(44).height(44).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText('退出设置，返回工作区').onClick(this.onExit)
          Text('设置').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        }.height(44).width('100%').border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
        Column({ space: 4 }) {
          this.item('connections', 'server', 'SSH 连接', this.hostCount)
          this.item('credentials', 'shield', '密钥与密码', this.credentialCount)
          this.item('terminal', 'terminal', '终端外观', -1)
          this.item('accounts', 'agent', '模型与账号', this.accountCount)
          this.item('plugins', 'settings', '内置插件', 2)
        }.width('100%').padding({ top: 10, left: 8, right: 8 })
        Blank().layoutWeight(1)
      }.id('settings-sidebar').width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
        .border({ width: { right: 1 }, color: $r('app.color.divider_color') })
    }.width('100%').height('100%')
  }
}
