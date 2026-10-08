import { AppBrand } from '../../../shared/components/AppBrand';
import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
import { SettingsCategory, SETTINGS_GROUPS, SettingsNavigationGroup, SettingsNavigationItem } from '../model/SettingsNavigation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

@Component
export struct SettingsSidebar {
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentBackground') private accentBackground: string = '#E9EEFC';
  @Prop selected: SettingsCategory = 'connections';
  onSelect: (category: SettingsCategory) => void = (_category: SettingsCategory): void => {};
  onExit: () => void = (): void => {};

  @Builder private item(category: SettingsCategory, icon: string, label: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        WorkbenchIcon({ name: icon, iconSize: 18, color: this.selected === category ? this.accent : $r('app.color.text_secondary') })
        Text(label).fontSize(14).fontWeight(this.selected === category ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.selected === category ? this.accent : $r('app.color.text_secondary')).layoutWeight(1).maxLines(2)
      }.width('100%').padding({ left: 12, right: 12 })
    }.id('settings-nav-' + category).constraintSize({ minHeight: M.touchSize }).width('100%').padding({ top: 8, bottom: 8 }).borderRadius(M.controlRadius)
      .backgroundColor(this.selected === category ? this.accentBackground : Color.Transparent)
      .accessibilityText(label + (this.selected === category ? '，已选择' : ''))
      .onClick(() => this.onSelect(category))
  }

  @Builder private group(label: string) {
    Text(label).fontSize(M.typeCaption).fontColor($r('app.color.text_muted')).width('100%')
      .padding({ left: 12, top: M.spaceXl, bottom: M.spaceSm })
  }
  build() {
    Stack() {
      SafeAreaPaint({ coverTop: true, paintColor: $r('app.color.settings_navigation') })
      Column() {
        Row() {
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
            .id('settings-exit').width(44).height(44).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText('退出设置，返回工作区').onClick(this.onExit)
          Text('设置').fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).layoutWeight(1)
        }.height(64).width('100%').padding({ top: M.spaceSm, left: M.spaceXs })
        Scroll() {
          Column({ space: 3 }) {
            ForEach(SETTINGS_GROUPS, (group: SettingsNavigationGroup) => {
              this.group(group.title)
              ForEach(group.items, (entry: SettingsNavigationItem) => {
                this.item(entry.category, entry.icon, entry.title)
              }, (entry: SettingsNavigationItem) => entry.category)
            }, (group: SettingsNavigationGroup) => group.title)
          }.width('100%').padding({ left: 12, right: 12, bottom: 12 })
        }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Off)
        Button({ type: ButtonType.Normal }) {
          AppBrand({ iconSize: 26, textSize: 12 })
        }.id('settings-sidebar-brand').width('100%').height(56).padding({ left: 18, right: 18 })
          .borderRadius(0).backgroundColor(this.selected === 'about' ? this.accentBackground : Color.Transparent)
          .accessibilityText('关于 AgentGo，查看版本信息').onClick(() => this.onSelect('about'))
      }.id('settings-sidebar').width('100%').height('100%').backgroundColor($r('app.color.settings_navigation'))
    }.width('100%').height('100%')
  }
}
