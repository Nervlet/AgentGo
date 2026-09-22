import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
@Component
export struct ProjectSessionPicker {
  @Prop projects: ProjectProfile[] = [];
  @Prop hosts: HostProfile[] = [];
  @Prop selectedProjectId: string = '';
  @Prop globalSelected: boolean = false;
  onSelect: (projectId: string) => void = (_id: string): void => {};
  onGlobal: () => void = (): void => {};
  onNewProject: () => void = (): void => {};
  build() {
    List() {
      ListItem() {
        Text('各环境的未发送草稿会单独保留。').fontSize(12).fontColor($r('app.color.text_muted'))
          .width('100%').padding({ left: 14, right: 14, top: 8, bottom: 12 })
      }
      ForEach(this.projects, (project: ProjectProfile) => {
        ListItem() {
          Button({ type: ButtonType.Normal, stateEffect: false }) {
            Row({ space: 10 }) {
              WorkbenchIcon({ name: 'folder', iconSize: 16, strokeWidth: 1.4 })
              Column({ space: 4 }) {
                Text(project.name).fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
                Text((this.hosts.find((host: HostProfile) => host.id === project.locations[0]?.hostId)?.name ?? '') + ' · ' + (project.locations[0]?.directory ?? ''))
                  .fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              if (this.selectedProjectId === project.id) WorkbenchIcon({ name: 'check', iconSize: 16, strokeWidth: 1.4 })
            }.width('100%')
          }.id('session-project-' + project.id).width('100%').constraintSize({ minHeight: 60 }).padding(12).borderRadius(0)
            .backgroundColor(this.selectedProjectId === project.id ? $r('app.color.navigation_selected') : Color.Transparent)
            .accessibilityText(project.name + '，' + (this.hosts.find((host: HostProfile) => host.id === project.locations[0]?.hostId)?.name ?? '') + '，选择会话环境')
            .onClick(() => this.onSelect(project.id))
        }
      }, (project: ProjectProfile) => project.id)
      ListItem() {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row({ space: 10 }) {
            Image($r('app.media.agentgo_brand')).width(18).height(18).borderRadius(4).clip(true).draggable(false)
            Column({ space: 4 }) {
              Text('全局会话').fontSize(14).fontColor($r('app.color.text_primary')).width('100%')
              Text('手机执行 · 不绑定机器和项目').fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
            }.layoutWeight(1)
            if (this.globalSelected) WorkbenchIcon({ name: 'check', iconSize: 16, strokeWidth: 1.4 })
          }.width('100%')
        }.id('session-global').width('100%').constraintSize({ minHeight: 60 }).padding(12).borderRadius(0)
          .backgroundColor(this.globalSelected ? $r('app.color.navigation_selected') : Color.Transparent)
          .accessibilityText('选择全局会话，在手机执行').onClick(this.onGlobal)
      }
      ListItem() {
        Button({ type: ButtonType.Normal }) { ActionLabel({ label: '新建项目', icon: 'folder-plus', textSize: 13 }) }
          .id('session-picker-new-project').width('100%').height(48).backgroundColor(Color.Transparent).onClick(this.onNewProject)
      }
    }.width('100%').height('100%').scrollBar(BarState.Auto).scrollBarWidth(2)
  }
}
