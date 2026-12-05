import { WindowHeader } from '../../../shared/components/WindowHeader';
import { localized } from '../../../shared/i18n/Localization';
import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
import { SettingsCategory, settingsGroups, SettingsNavigationGroup, SettingsNavigationItem } from '../model/SettingsNavigation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { IconButton } from '../../../shared/components/IconButton';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { SettingsAboutRow } from './SettingsAboutRow';

@Component
export struct SettingsSidebar {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }
  private navigationGroups(): SettingsNavigationGroup[] { this.appLanguageRevision; return settingsGroups(this.showLocalEnvironments); }
  private navigationTitle(category: SettingsCategory): string {
    this.appLanguageRevision;
    for (const group of this.navigationGroups()) {
      const entry = group.items.find((item: SettingsNavigationItem): boolean => item.category === category);
      if (entry) return entry.title;
    }
    return '';
  }
  private navigationGroupTitle(category: SettingsCategory): string {
    this.appLanguageRevision;
    return this.navigationGroups().find((group: SettingsNavigationGroup): boolean => group.items[0].category === category)?.title ?? '';
  }

  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentBackground') private accentBackground: string = '#E9EEFC';
  @Prop selected: SettingsCategory = 'connections';
  @Prop showLocalEnvironments: boolean = false;
  onSelect: (category: SettingsCategory) => void = (_category: SettingsCategory): void => {};
  onExit: () => void = (): void => {};

  @Builder private item(category: SettingsCategory, icon: string, label: string) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: M.spaceSm }) {
        WorkbenchIcon({ name: icon, iconSize: 18, color: this.selected === category ? this.accent : $r('app.color.text_secondary') })
        Text(this.navigationTitle(category)).fontSize(M.typeBody).fontWeight(this.selected === category ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.selected === category ? this.accent : $r('app.color.text_secondary')).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.width('100%').padding({ left: 10, right: M.spaceSm })
    }.id('settings-nav-' + category).constraintSize({ minHeight: M.touchSize }).width('100%').padding({ top: M.spaceSm, bottom: M.spaceSm }).borderRadius(M.controlRadius)
      .backgroundColor(this.selected === category ? this.accentBackground : Color.Transparent)
      .accessibilityText(this.navigationTitle(category) + (this.selected === category ? this.localized($r('app.string.settings_selected_325')) : ''))
      .onClick(() => this.onSelect(category))
  }

  @Builder private group(category: SettingsCategory) {
    Text(this.navigationGroupTitle(category)).fontSize(M.typeCaption).fontColor($r('app.color.text_muted')).width('100%')
      .padding({ left: 10, top: M.spaceXl, bottom: M.spaceSm })
  }
  build() {
    Stack() {
      SafeAreaPaint({ coverTop: true, paintColor: $r('app.color.settings_navigation') })
      Column() {
        WindowHeader() {
          Row() {
            IconButton({ buttonId: 'settings-exit', icon: 'chevron-left', label: this.localized($r('app.string.settings_exit_settings_and_return_to_workspace_614')),
              onAction: (): void => this.onExit() })
            Text(this.localized($r('app.string.settings_settings_184'))).fontSize(M.pageNestedTitle).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).layoutWeight(1)
          }.constraintSize({ minHeight: 64 }).width('100%').padding({ top: M.spaceSm, left: M.spaceXs })
        }
        Scroll() {
          Column({ space: 3 }) {
            ForEach(this.navigationGroups(), (group: SettingsNavigationGroup) => {
              this.group(group.items[0].category)
              ForEach(group.items, (entry: SettingsNavigationItem) => {
                this.item(entry.category, entry.icon, entry.title)
              }, (entry: SettingsNavigationItem) => entry.category)
            }, (group: SettingsNavigationGroup) => group.items[0].category)
            SettingsAboutRow({ rowId: 'settings-nav-about', compact: true, selected: this.selected === 'about', onOpen: (): void => this.onSelect('about') })
          }.width('100%').padding({ left: M.spaceSm, right: M.spaceSm, bottom: M.spaceMd }).alignItems(HorizontalAlign.Start)
        }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Off)
      }.id('settings-sidebar').width('100%').height('100%').backgroundColor($r('app.color.settings_navigation'))
    }.width('100%').height('100%')
  }
}
