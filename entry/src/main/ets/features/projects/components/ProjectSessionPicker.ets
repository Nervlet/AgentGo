import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { localized } from '../../../shared/i18n/Localization';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { FormAction } from '../../../shared/components/FormAction';
@Component
export struct ProjectSessionPicker {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop projects: ProjectProfile[] = [];
  @Prop hosts: HostProfile[] = [];
  @Prop selectedProjectId: string = '';
  @Prop globalSelected: boolean = false;
  onSelect: (projectId: string) => void = (_id: string): void => {};
  onGlobal: () => void = (): void => {};
  onNewProject: () => void = (): void => {};
  build() {
    List() {
      ForEach(this.projects, (project: ProjectProfile) => {
        ListItem() {
          Button({ type: ButtonType.Normal, stateEffect: false }) {
            Row({ space: 10 }) {
              WorkbenchIcon({ name: 'folder', iconSize: 16, strokeWidth: 1.4 })
              Column({ space: 4 }) {
                Text(project.name).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).width('100%')
                Text((this.hosts.find((host: HostProfile) => host.id === project.locations[0]?.hostId)?.name ?? '') + ' · ' + (project.locations[0]?.directory ?? ''))
                  .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              if (this.selectedProjectId === project.id) WorkbenchIcon({ name: 'check', iconSize: 16, strokeWidth: 1.4 })
            }.width('100%')
          }.id('session-project-' + project.id).width('100%').constraintSize({ minHeight: 60 }).padding(12).borderRadius(0)
            .backgroundColor(this.selectedProjectId === project.id ? $r('app.color.navigation_selected') : Color.Transparent)
            .accessibilityText(this.localized($r('app.string.chat_choose_environment_label'), project.name, this.hosts.find((host: HostProfile) => host.id === project.locations[0]?.hostId)?.name ?? ''))
            .onClick(() => this.onSelect(project.id))
        }
      }, (project: ProjectProfile) => project.id)
      ListItem() {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row({ space: 10 }) {
            Image($r('app.media.agentgo_brand')).width(18).height(18).borderRadius(4).clip(true).draggable(false)
            Text($r('app.string.chat_local_global_chat')).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
            if (this.globalSelected) WorkbenchIcon({ name: 'check', iconSize: 16, strokeWidth: 1.4 })
          }.width('100%')
        }.id('session-global').width('100%').constraintSize({ minHeight: 52 }).padding(12).borderRadius(0)
          .backgroundColor(this.globalSelected ? $r('app.color.navigation_selected') : Color.Transparent)
          .accessibilityText(this.localized($r('app.string.chat_choose_global_chat_runs_on_your_phone'))).onClick(this.onGlobal)
      }
      ListItem() {
        Row() {
          FormAction({ actionId: 'session-picker-new-project', label: this.localized($r('app.string.chat_new_project_419')), icon: 'folder-plus', quiet: true,
            onAction: this.onNewProject })
        }.width('100%').constraintSize({ minHeight: 48 }).justifyContent(FlexAlign.Center)
      }
    }.width('100%').height('100%').scrollBar(BarState.Auto).scrollBarWidth(2)
  }
}
