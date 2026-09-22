import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

/** Settings and archive recovery are peer destinations. */
@Component
export struct ProjectSidebarFooter {
  onArchives: () => void = (): void => {};
  onSettings: () => void = (): void => {};

  @Builder private action(id: string, label: string, icon: string, description: string, action: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 6 }) {
        WorkbenchIcon({ name: icon, iconSize: 14, strokeWidth: 1.4 })
        Text(label).fontSize(12).fontColor($r('app.color.text_secondary'))
      }.width('100%').padding({ left: 10 })
    }.id(id).layoutWeight(1).height(44).padding(0).borderRadius(9)
      .backgroundColor(Color.Transparent).accessibilityText(description).onClick(action)
  }

  build() {
    Row() {
      this.action('drawer-settings', '设置', 'settings', '设置', this.onSettings)
      this.action('drawer-archives', '归档', 'archive', '会话归档', this.onArchives)
    }.id('project-sidebar-footer').width('100%').padding({ left: 8, right: 8, top: 4, bottom: 4 })
      .border({ width: { top: 0.5 }, color: $r('app.color.subtle_border') })
  }
}
