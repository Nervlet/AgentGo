import { localized } from '../../../shared/i18n/Localization';
import { IconButton } from '../../../shared/components/IconButton';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

/** Settings and archive recovery are peer destinations. */
@Component
export struct ProjectSidebarFooter {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  onArchives: () => void = (): void => {};
  onSettings: () => void = (): void => {};

  @Prop count: number = 0;

  @Prop treeVisible: boolean = false;
  onToggleProjects: () => void = () => {};

  build() {
    Row() {
      IconButton({ icon: 'settings-gear', buttonId: 'drawer-settings', iconSize: M.workbenchIcon, subtleHover: true,
        groupSize: 3, groupIndex: 0, color: $r('app.color.workbench_muted'),
        label: this.localized($r('app.string.chat_settings')), onAction: this.onSettings })
      IconButton({ icon: 'archive', buttonId: 'drawer-archives', iconSize: M.workbenchIcon, subtleHover: true,
        groupSize: 3, groupIndex: 1, color: $r('app.color.workbench_muted'),
        label: this.localized($r('app.string.chat_archived_chats_483')) + ' ' + this.count, onAction: this.onArchives })
      IconButton({ icon: 'server', buttonId: 'drawer-hosts', iconSize: M.workbenchIcon, subtleHover: true, selected: this.treeVisible,
        groupSize: 3, groupIndex: 2, color: $r('app.color.workbench_muted'),
        label: this.localized(this.treeVisible ? $r('app.string.wb_all') : $r('app.string.wb_tree')), onAction: this.onToggleProjects })
    }.id('project-sidebar-footer').width('100%').constraintSize({ minHeight: M.touchSize })
  }
}
