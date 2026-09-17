import { AppBrand } from '../../../shared/components/AppBrand';
import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
import { SettingsCategory } from '../model/SettingsNavigation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

@Component
export struct SettingsSidebar {
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentBackground') private accentBackground: string = '#E9EEFC';
  @Prop selected: SettingsCategory = 'connections';
  @Prop hostCount: number = 0;
  @Prop credentialCount: number = 0;
  @Prop accountCount: number = 0;
  onSelect: (category: SettingsCategory) => void = (_category: SettingsCategory): void => {};
  onExit: () => void = (): void => {};

  private count(category: SettingsCategory): number {
    if (category === 'connections') return this.hostCount;
    if (category === 'credentials') return this.credentialCount;
    if (category === 'accounts') return this.accountCount;
    return -1;
  }

  @Builder private item(category: SettingsCategory, icon: string, label: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        WorkbenchIcon({ name: icon, iconSize: 18, color: this.selected === category ? this.accent : $r('app.color.text_secondary') })
        Text(label).fontSize(14).fontWeight(this.selected === category ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.selected === category ? this.accent : $r('app.color.text_primary')).layoutWeight(1).maxLines(1)
        if (this.count(category) >= 0) Text(this.count(category).toString()).fontSize(11).fontColor($r('app.color.text_muted'))
      }.width('100%').padding({ left: 12, right: 12 })
    }.id('settings-nav-' + category).height(48).width('100%').padding(0).borderRadius(8)
      .backgroundColor(this.selected === category ? this.accentBackground : Color.Transparent)
      .accessibilityText(label + (this.selected === category ? '，已选择' : ''))
      .onClick(() => this.onSelect(category))
  }

  @Builder private group(label: string) {
    Text(label).fontSize(10).fontColor($r('app.color.text_muted')).width('100%')
      .padding({ left: 12, top: 18, bottom: 6 })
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
        Scroll() {
          Column({ space: 3 }) {
            this.group('连接与服务')
            this.item('connections', 'server', 'SSH 连接')
            this.item('accounts', 'agent', '模型服务')
            this.group('安全')
            this.item('credentials', 'shield', '密钥与密码')
            this.group('工作偏好')
            this.item('terminal', 'palette', 'App 外观')
            this.item('agents', 'file', 'AGENTS.md')
            this.item('plugins', 'settings', '插件')
            this.group('帮助与支持')
            this.item('feedback', 'chat', '问题与反馈')
          }.width('100%').padding({ left: 8, right: 8, bottom: 12 })
        }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Off)
        AppBrand({ iconSize: 26, textSize: 12 })
          .id('settings-sidebar-brand').padding({ left: 18, right: 18, top: 12, bottom: 16 })
      }.id('settings-sidebar').width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
        .border({ width: { right: 1 }, color: $r('app.color.divider_color') })
    }.width('100%').height('100%')
  }
}
