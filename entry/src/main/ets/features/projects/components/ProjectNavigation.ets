import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession, ProjectNavigationState } from '../../../core/workspace/WorkbenchModels';
import { ProjectHostGroup, ProjectNavigationRow } from '../model/ProjectNavigation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';

/** Flat, keyed rows render a shallow tree; execution and persistence belong to the page. */
@Component
export struct ProjectNavigation {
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
  @Builder private machineRow(group: ProjectHostGroup) {
    Row({ space: 0 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 5 }) {
          WorkbenchIcon({ name: this.navigation.collapsedHostIds.includes(group.id) ? 'server-collapsed' : 'server', iconSize: 16 })
          Text(group.host.name + (group.host.removed ? ' · 已移除' : ''))
            .fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%')
      }.id('machine-group-' + group.id).height(44).layoutWeight(1).padding({ left: 4, right: 4 }).borderRadius(6)
        .backgroundColor(Color.Transparent).accessibilityText(group.host.name +
          (this.navigation.collapsedHostIds.includes(group.id) ? '，已收起，点击展开项目' : '，已展开，点击收起项目') +
          (!group.host.removed ? '，长按管理连接' : ''))
        .onClick(() => this.onToggleHost(group.id))
        .gesture(LongPressGesture({ repeat: false }).onAction(() => {
          if (!group.host.removed) this.onManageHost(group.host);
        }))
      if (!this.manageMode && !this.archivedView && !group.host.removed) {
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'folder-plus', iconSize: 18 }) }
          .id('machine-new-project-' + group.id).width(44).height(44).padding(0).borderRadius(6).backgroundColor(Color.Transparent)
          .accessibilityText('在 ' + group.host.name + ' 添加项目目录').onClick(() => this.onNewProject(group.id))
      }
    }.width('100%')
  }
  @Builder private projectRow(project: ProjectProfile) {
    Row({ space: 0 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 5 }) {
          WorkbenchIcon({ name: this.manageMode || this.navigation.collapsedProjectIds.includes(project.id) ? 'folder' : 'folder-open', iconSize: 16 })
          Text(project.name).fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.manageMode) WorkbenchIcon({ name: 'chevron-right', iconSize: 14 })
        }.width('100%')
      }.id('project-group-' + project.id).height(44).layoutWeight(1).padding({ left: 6, right: 4 }).borderRadius(6)
        .backgroundColor(Color.Transparent).accessibilityText(project.name + '，' + (project.locations[0]?.directory ?? '待配置') +
          (this.manageMode ? '，点击管理项目' : (this.navigation.collapsedProjectIds.includes(project.id) ? '，已收起，点击展开会话，长按查看项目' : '，已展开，点击收起会话，长按查看项目')))
        .onClick(() => { if (this.manageMode) this.onManageProject(project); else this.onToggleProject(project.id); })
        .gesture(LongPressGesture({ repeat: false }).onAction(() => this.onManageProject(project)))
      if (!this.manageMode && !this.archivedView) {
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'compose', iconSize: 18 }) }
          .id('project-new-task-' + project.id).width(44).height(44).padding(0).borderRadius(6).backgroundColor(Color.Transparent)
          .accessibilityText('在 ' + project.name + ' 新建会话').onClick(() => this.onNewTask(project.id))
      }
    }.width('100%').padding({ left: 8 })
  }
  @Builder private taskRow(task: TaskSession) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 4 }) {
        Text(task.title).fontSize(14).fontColor($r('app.color.text_primary')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (this.manageMode) WorkbenchIcon({ name: 'chevron-right', iconSize: 14 })
      }.width('100%').padding({ left: 24, right: 8 })
    }.id('task-session-' + task.id).width('100%').height(44).padding(0).borderRadius(7)
      .backgroundColor(task.id === this.selectedTaskId ? $r('app.color.raised_background') : Color.Transparent)
      .accessibilityText(task.title + (this.manageMode ? '，点击管理会话' : '，点击打开，长按管理'))
      .onClick(() => { if (this.manageMode) this.onManageTask(task); else this.onSelectTask(task); })
      .gesture(LongPressGesture({ repeat: false }).onAction(() => this.onManageTask(task)))
  }
  @Builder private emptyRow(row: ProjectNavigationRow) {
    if (this.manageMode) {
      Text(row.project ? '暂无会话' : '暂无项目目录').fontSize(11).fontColor($r('app.color.text_muted')).width('100%').height(32).padding({ left: 24 })
    } else {
      Button({ type: ButtonType.Normal }) {
        ActionLabel({ label: row.project ? '新建会话' : '添加项目目录', icon: row.project ? 'compose' : 'folder-plus', color: $r('app.color.text_secondary'), textSize: 12 })
      }.id(row.id).width('100%').height(44).fontSize(12).padding({ left: row.project ? 24 : 14, right: 4 })
        .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
        .onClick(() => { if (row.project) this.onNewTask(row.project.id); else this.onNewProject(row.group.id); })
    }
  }
  build() {
    List({ scroller: this.scroller, space: 0 }) {
      ForEach(this.rows, (row: ProjectNavigationRow) => {
        ListItem() {
          if (row.kind === 'host') this.machineRow(row.group)
          else if (row.kind === 'project' && row.project) this.projectRow(row.project)
          else if (row.kind === 'task' && row.task) this.taskRow(row.task)
          else this.emptyRow(row)
        }.width('100%')
      }, (row: ProjectNavigationRow) => row.id)
    }.id('project-navigation-tree').width('100%').height('100%').padding({ left: 8, right: 8 })
      .scrollBar(BarState.Auto).scrollBarWidth(3).onAppear(() => this.revealSelection())
  }
}
