import { ProjectListMode } from '../model/ProjectNavigation';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

/** Each list has one exit; fixed action widths keep the exit and settings in place. */
@Component
export struct ProjectSidebarFooter {
  @Prop mode: ProjectListMode = 'projects';
  onManage: () => void = (): void => {};
  onArchives: () => void = (): void => {};
  onReturn: () => void = (): void => {};
  onSettings: () => void = (): void => {};

  @Builder private action(id: string, label: string, icon: string, description: string, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      ActionLabel({ label, icon, color: $r('app.color.text_secondary'), textSize: 13 })
    }.id(id).width(64).height(44).padding(0).borderRadius(6)
      .backgroundColor(Color.Transparent).accessibilityText(description).onClick(action)
  }

  build() {
    Row() {
      Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'settings', iconSize: 18 }) }
        .id('drawer-settings').width(44).height(44).padding(0).borderRadius(6)
        .backgroundColor(Color.Transparent).accessibilityText('设置').onClick(this.onSettings)
      if (this.mode === 'projects') {
        this.action('drawer-manage', '管理', 'edit', '管理项目和会话', this.onManage)
        this.action('drawer-archives', '归档', 'archive', '查看已归档项目和会话', this.onArchives)
      } else if (this.mode === 'manage') {
        this.action('drawer-manage', '完成', 'check', '完成管理，返回项目列表', this.onReturn)
      } else {
        this.action('drawer-archive-back', '返回', 'chevron-left', '返回项目列表', this.onReturn)
      }
      Blank().layoutWeight(1)
    }.id('project-sidebar-footer').width('100%').padding({ left: 8, right: 8, top: 4, bottom: 4 })
      .border({ width: { top: 0.5 }, color: $r('app.color.divider_color') })
  }
}
