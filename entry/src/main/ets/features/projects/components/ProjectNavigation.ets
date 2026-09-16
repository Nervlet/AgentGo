import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession, ProjectNavigationState } from '../../../core/workspace/WorkbenchModels';
import { ProjectHostGroup, ProjectNavigationRow } from '../model/ProjectNavigation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

/** Flat, keyed rows render a shallow tree; execution and persistence belong to the page. */
@Component
export struct ProjectNavigation {
  @StorageProp('appAccentColor') private accent: string = '#4B78E6';
  @StorageProp('appAccentBackground') private accentBackground: string = '#EAF0FF';
  @Prop rows: ProjectNavigationRow[] = [];
  @Prop navigation: ProjectNavigationState = { collapsedHostIds: [], collapsedProjectIds: [] };
  @Prop selectedTaskId: string = '';
  @Prop manageMode: boolean = false;
  @Prop archivedView: boolean = false;
  @Prop @Watch('revealSelection') revealId: string = '';
  scroller: Scroller = new Scroller();
  onRevealHandled: (id: string) => void = (_id: string): void => {};
  onToggleHost: (id: string) => void = (_id: string): void => {};
  onToggleProject: (id: string) => void = (_id: string): void => {};
  onNewProject: (hostId: string) => void = (_id: string): void => {};
  onNewGlobal: () => void = () => {};
  onNewTask: (projectId: string) => void = (_id: string): void => {};
  onManageHost: (host: HostProfile) => void = (_host: HostProfile): void => {};
  onManageProject: (project: ProjectProfile) => void = (_project: ProjectProfile): void => {};
  onManageTask: (task: TaskSession) => void = (_task: TaskSession): void => {};
  onSelectTask: (task: TaskSession) => void = (_task: TaskSession): void => {};
  private revealTimer: number = -1;

  aboutToDisappear(): void { if (this.revealTimer !== -1) clearTimeout(this.revealTimer); }
  private revealSelection(): void {
    if (this.revealTimer !== -1) clearTimeout(this.revealTimer);
    if (!this.revealId) return;
    const requested = this.revealId;
    this.revealTimer = setTimeout((): void => {
      this.revealTimer = -1;
      const index = this.rows.findIndex((row: ProjectNavigationRow) => row.id === requested);
      if (index < 0 || this.revealId !== requested) return;
      this.scroller.scrollToIndex(index, false, ScrollAlign.AUTO);
      this.onRevealHandled(requested);
    }, 0);
  }
  @Builder private globalRow() {
    Row() {
      Text('全局会话').fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      if (!this.archivedView && !this.manageMode) {
        Button({ type: ButtonType.Normal, stateEffect: false }) { WorkbenchIcon({ name: 'compose', iconSize: 18 }) }
          .id('global-new-session').width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText('新建全局会话，不绑定机器或项目').onClick(this.onNewGlobal)
      }
    }.id('global-sessions').height(44).width('100%').padding({ left: 10 })
      .margin({ top: this.rows[0]?.kind === 'global' ? 0 : 12 })
      .border({ width: { top: this.rows[0]?.kind === 'global' ? 0 : 0.5 }, color: $r('app.color.divider_color') })
  }
  @Builder private machineRow(group: ProjectHostGroup) {
    Row({ space: 0 }) {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Row({ space: 8 }) {
          WorkbenchIcon({ name: this.navigation.collapsedHostIds.includes(group.id) ? 'server-collapsed' : 'server', iconSize: 16 })
          Text(group.host.name + (group.host.removed ? ' · 已移除' : ''))
            .fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
            .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
      }.id('machine-group-' + group.id).height(44).layoutWeight(1).padding({ left: 10, right: 4 }).borderRadius(9)
        .backgroundColor(Color.Transparent).accessibilityText(group.host.name +
          (this.navigation.collapsedHostIds.includes(group.id) ? '，已收起，点击展开项目' : '，已展开，点击收起项目') +
          (!group.host.removed ? '，长按管理连接' : ''))
        .onClick(() => this.onToggleHost(group.id))
        .gesture(LongPressGesture({ repeat: false }).onAction(() => {
          if (!group.host.removed) this.onManageHost(group.host);
        }))
      if (!this.manageMode && !this.archivedView && !group.host.removed) {
        Button({ type: ButtonType.Normal, stateEffect: false }) { WorkbenchIcon({ name: 'folder-plus', iconSize: 18 }) }
          .id('machine-new-project-' + group.id).width(44).height(44).padding(0).borderRadius(9).backgroundColor(Color.Transparent)
          .accessibilityText('在 ' + group.host.name + ' 添加项目目录').onClick(() => this.onNewProject(group.id))
      }
    }.width('100%').margin({ top: this.rows[0]?.id === 'host-' + group.id ? 0 : 8 })
  }
  @Builder private projectRow(project: ProjectProfile) {
    Row({ space: 0 }) {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Row({ space: 8 }) {
          WorkbenchIcon({ name: this.manageMode || this.navigation.collapsedProjectIds.includes(project.id) ? 'folder' : 'folder-open', iconSize: 16 })
          Text(project.name).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.manageMode) WorkbenchIcon({ name: 'chevron-right', iconSize: 14 })
        }.width('100%')
      }.id('project-group-' + project.id).height(44).layoutWeight(1).padding({ left: 8, right: 4 }).borderRadius(9)
        .backgroundColor(Color.Transparent).accessibilityText(project.name + '，' + (project.locations[0]?.directory ?? '待配置') +
          (this.manageMode ? '，点击管理项目' : (this.navigation.collapsedProjectIds.includes(project.id) ? '，已收起，点击展开会话，长按查看项目' : '，已展开，点击收起会话，长按查看项目')))
        .onClick(() => { if (this.manageMode) this.onManageProject(project); else this.onToggleProject(project.id); })
        .gesture(LongPressGesture({ repeat: false }).onAction(() => this.onManageProject(project)))
      if (!this.manageMode && !this.archivedView) {
        Button({ type: ButtonType.Normal, stateEffect: false }) { WorkbenchIcon({ name: 'compose', iconSize: 18 }) }
          .id('project-new-task-' + project.id).width(44).height(44).padding(0).borderRadius(9).backgroundColor(Color.Transparent)
          .accessibilityText('在 ' + project.name + ' 新建会话').onClick(() => this.onNewTask(project.id))
      }
    }.width('100%').padding({ left: 12 })
  }
  @Builder private taskRow(task: TaskSession) {
    Row({ space: 6 }) {
      if (task.scope !== 'global') {
        Column().width(1).height(44).backgroundColor($r('app.color.divider_color')).hitTestBehavior(HitTestMode.None)
      }
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Row({ space: 4 }) {
          Text(task.title).fontSize(14).fontColor(task.id === this.selectedTaskId ? this.accent : $r('app.color.text_primary'))
            .fontWeight(task.id === this.selectedTaskId ? FontWeight.Medium : FontWeight.Normal).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (this.manageMode) WorkbenchIcon({ name: 'chevron-right', iconSize: 14 })
        }.width('100%').padding({ left: 10, right: 10 })
      }.id('task-session-' + task.id).layoutWeight(1).height(44).padding(0).borderRadius(9)
        .backgroundColor(task.id === this.selectedTaskId ? this.accentBackground : Color.Transparent)
        .accessibilityText(task.title + (this.manageMode ? '，点击管理会话' : '，点击打开，长按管理'))
        .onClick(() => { if (this.manageMode) this.onManageTask(task); else this.onSelectTask(task); })
        .gesture(LongPressGesture({ repeat: false }).onAction(() => this.onManageTask(task)))
    }.width('100%').padding({ left: task.scope === 'global' ? 0 : 28 })
  }
  @Builder private emptyRow(row: ProjectNavigationRow) {
    Text(row.project ? '暂无会话' : '暂无项目目录').fontSize(11).fontColor($r('app.color.text_muted'))
      .width('100%').height(32).textAlign(TextAlign.Start).padding({ left: row.project ? 45 : 44 })
  }
  build() {
    List({ scroller: this.scroller, space: 0 }) {
      ForEach(this.rows, (row: ProjectNavigationRow) => {
        ListItem() {
          if (row.kind === 'global') this.globalRow()
          else if (row.kind === 'host' && row.group) this.machineRow(row.group)
          else if (row.kind === 'project' && row.project) this.projectRow(row.project)
          else if (row.kind === 'task' && row.task) this.taskRow(row.task)
          else this.emptyRow(row)
        }.width('100%')
      }, (row: ProjectNavigationRow) => row.id)
    }.id('project-navigation-tree').width('100%').height('100%').padding({ left: 8, right: 8, top: 4, bottom: 8 })
      .scrollBar(BarState.Auto).scrollBarWidth(3).onAppear(() => this.revealSelection())
  }
}
