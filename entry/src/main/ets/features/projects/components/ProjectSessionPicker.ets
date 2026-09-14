import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
@Component
export struct ProjectSessionPicker {
  @Prop projects: ProjectProfile[] = [];
  @Prop hosts: HostProfile[] = [];
  onSelect: (projectId: string) => void = (_id: string): void => {};
  onNewProject: () => void = (): void => {};
  build() {
    List() {
      ForEach(this.projects, (project: ProjectProfile) => {
        ListItem() {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 10 }) {
              WorkbenchIcon({ name: 'folder', iconSize: 18 })
              Column({ space: 4 }) {
                Text(project.name).fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
                Text((this.hosts.find((host: HostProfile) => host.id === project.locations[0]?.hostId)?.name ?? '') + ' · ' + (project.locations[0]?.directory ?? ''))
                  .fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              WorkbenchIcon({ name: 'chevron-right', iconSize: 14 })
            }.width('100%')
          }.id('session-project-' + project.id).width('100%').constraintSize({ minHeight: 60 }).padding(12).borderRadius(0)
            .backgroundColor(Color.Transparent).accessibilityText('在 ' + project.name + ' 新建会话').onClick(() => this.onSelect(project.id))
        }
      }, (project: ProjectProfile) => project.id)
      ListItem() {
        Button({ type: ButtonType.Normal }) { ActionLabel({ label: '新建项目', icon: 'folder-plus', textSize: 13 }) }
          .id('session-picker-new-project').width('100%').height(48).backgroundColor(Color.Transparent).onClick(this.onNewProject)
      }
    }.width('100%').height('100%').scrollBar(BarState.Auto).scrollBarWidth(2)
  }
}
