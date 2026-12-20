import { ToolKind, workbenchToolIcon } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

@Component
export struct ConversationProjectMenu {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop machine: string = '';
  @Prop project: string = '';
  @Prop branch: string = '';
  @Prop availableHeight: number = 0;
  onManageHost: () => void = () => {};
  onManageProject: () => void = () => {};
  onOpenTool: (kind: ToolKind) => void = () => {};

  private label(resource: Resource): string {
    this.appLanguageRevision;
    return localized(resource);
  }

  @Builder private item(id: string, icon: string, title: string, action: () => void, description: string = '') {
    Button({ type: ButtonType.Normal }) {
      Row({ space: M.spaceMd }) {
        WorkbenchIcon({ name: icon, iconSize: M.workbenchIcon, color: $r('app.color.workbench_secondary') })
        Text(title).layoutWeight(1).fontSize(M.typeBody).fontColor($r('app.color.text_primary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (description) {
          WorkbenchIcon({ name: 'chevron-right', iconSize: M.iconSmall, color: $r('app.color.workbench_muted') })
        }
      }.width('100%')
    }.id(id).width('100%').constraintSize({ minHeight: M.touchSize })
      .padding({ left: M.spaceMd, right: M.spaceMd, top: M.spaceSm, bottom: M.spaceSm })
      .borderRadius(M.controlRadius).backgroundColor(Color.Transparent).hoverEffect(HoverEffect.Highlight)
      .accessibilityText(title).accessibilityDescription(description).onClick(action)
  }

  build() {
    Scroll() {
      Column() {
        this.item('chat-project-host', 'server', this.machine, this.onManageHost, this.label($r('app.string.settings_edit_connection_604')))
        this.item('chat-project-settings', 'folder', this.project, this.onManageProject, this.label($r('app.string.chat_manage_project')))
        this.item('chat-project-files', workbenchToolIcon('tree'), this.label($r('app.string.workspace_files_2')), () => this.onOpenTool('tree'))
        this.item('chat-project-terminal', workbenchToolIcon('terminal'), this.label($r('app.string.workspace_terminal_2')),
          () => this.onOpenTool('terminal'))
        Divider().color($r('app.color.workbench_divider')).margin({ top: M.spaceSm, bottom: M.spaceSm })
        this.item('chat-project-git', workbenchToolIcon('git'), this.branch || this.label($r('app.string.chat_tools_git')),
          () => this.onOpenTool('git'), this.branch ? this.label($r('app.string.workspace_git_graph')) : '')
        this.item('chat-review-changes', workbenchToolIcon('diff'), this.label($r('app.string.wb_review')), () => this.onOpenTool('diff'))
      }.width('100%').padding(M.spaceSm)
    }.id('chat-project-menu').width('100%').constraintSize({ maxHeight: Math.max(M.touchSize * 2, this.availableHeight - 112) })
      .scrollBar(BarState.Auto).backgroundColor($r('app.color.composer_background'))
      .border({ width: 1, color: $r('app.color.workbench_divider'), radius: M.popupRadius }).clip(true)
  }
}
