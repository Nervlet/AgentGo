import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession, ProjectNavigationState } from '../../../core/workspace/WorkbenchModels';
import { ProjectNavigationRow, ProjectSessionShortcut } from '../model/ProjectNavigation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { SessionActivityEntry, SessionActivityState, taskActivity, activityDescription } from '../../../core/workspace/SessionActivity';
import { SessionActivityBadge } from './SessionActivityBadge';

/** Machine → project → session. Stable row keys preserve the tree's scroll position. */
@Component
export struct ProjectNavigation {
  @Prop rows: ProjectNavigationRow[] = [];
  @Prop navigation: ProjectNavigationState = { collapsedHostIds: [], collapsedProjectIds: [] };
  @Prop selectedTaskId: string = '';
  @Prop actionBusy: boolean = false;
  @Prop activities: SessionActivityEntry[] = [];
  @Prop @Watch('revealSelection') revealId: string = '';
  scroller: ListScroller = new ListScroller();
  onRevealHandled: (id: string) => void = (_id: string): void => {};
  onToggleHost: (id: string) => void = (_id: string): void => {};
  onTogglePinned: () => void = (): void => {};
  onToggleSection: (section: 'remote' | 'global' | 'recent' | 'active') => void = (_section: 'remote' | 'global' | 'recent' | 'active'): void => {};
  onManageHost: (host: HostProfile) => void = (_host: HostProfile): void => {};
  onToggleProject: (id: string) => void = (_id: string): void => {};
  onManageProject: (project: ProjectProfile) => void = (_project: ProjectProfile): void => {};
  onManageTask: (task: TaskSession) => void = (_task: TaskSession): void => {};
  onSelectTask: (task: TaskSession, shortcut: ProjectSessionShortcut) => void = (_task: TaskSession, _shortcut: ProjectSessionShortcut): void => {};
  onArchiveTask: (task: TaskSession) => void = (_task: TaskSession): void => {};
  onTogglePin: (task: TaskSession) => void = (_task: TaskSession): void => {};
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
  private sectionCollapsed(section: 'remote' | 'global' | 'recent' | 'active'): boolean {
    if (section === 'active') return this.navigation.activeCollapsed === true;
    if (section === 'recent') return this.navigation.recentCollapsed === true;
    return section === 'remote' ? this.navigation.remoteCollapsed === true : this.navigation.globalCollapsed === true;
  }

  private shortcut(row: ProjectNavigationRow): ProjectSessionShortcut {
    return row.kind === 'active-task' ? 'active' : row.kind === 'recent-task' ? 'recent' : row.kind === 'pinned-task' ? 'pinned' : '';
  }

  private activity(task: TaskSession): SessionActivityState { return taskActivity(task, this.activities); }
  private statusDescription(task: TaskSession): string {
    const value = activityDescription(this.activity(task), !!task.unreadReplyId);
    return value ? '，' + value : '';
  }

  private unreadDescription(count: number): string { return count > 0 ? '，' + count + ' 条新回复' : ''; }
  @Builder private unreadCount(count: number) {
    Text('新回复 ' + count).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.accent_color'))
      .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: ComponentMetrics.touchSize * 2 })
      .flexShrink(0).accessibilityLevel('no')
  }

  @Builder private sectionRow(section: 'remote' | 'global' | 'recent' | 'active', label: string, unread: number = 0) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 8 }) {
        Text(label).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_muted')).layoutWeight(1)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (unread > 0) this.unreadCount(unread)
        WorkbenchIcon({ name: this.sectionCollapsed(section) ? 'chevron-right' : 'chevron-down',
          iconSize: 12, strokeWidth: 1.4, color: $r('app.color.text_muted') })
      }.width('100%')
    }.id(section === 'remote' ? 'remote-machines' : section + '-sessions').constraintSize({ minHeight: ComponentMetrics.touchSize }).width('100%')
      .padding({ left: 10, right: 8, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs }).borderRadius(6).backgroundColor(Color.Transparent)
      .accessibilityText(label + this.unreadDescription(unread) + (this.sectionCollapsed(section) ? '，已收起，点击展开' : '，已展开，点击收起'))
      .onClick(() => this.onToggleSection(section))
  }

  private pinnedCount(): number {
    return this.rows.find((row: ProjectNavigationRow) => row.kind === 'pinned')?.count ?? 0;
  }

  @Builder private pinnedRow() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 8 }) {
        Text('已置顶').fontSize(11).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_muted')).layoutWeight(1)
        Text(this.pinnedCount().toString()).fontSize(11).fontColor($r('app.color.text_muted'))
        WorkbenchIcon({ name: this.navigation.pinnedCollapsed ? 'chevron-right' : 'chevron-down',
          iconSize: 12, strokeWidth: 1.4, color: $r('app.color.text_muted') })
      }.width('100%')
    }.id('sidebar-pinned').height(44).width('100%').padding({ left: 10, right: 8 }).borderRadius(6)
      .backgroundColor(Color.Transparent)
      .accessibilityText('已置顶，' + this.pinnedCount() + ' 个会话，' + (this.navigation.pinnedCollapsed ? '已收起，点击展开' : '已展开，点击收起'))
      .onClick(() => this.onTogglePinned())
  }

  @Builder private hostRow(host: HostProfile, unread: number) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 8 }) {
        WorkbenchIcon({ name: this.navigation.collapsedHostIds.includes(host.id) ? 'server-collapsed' : 'server',
          iconSize: 15, strokeWidth: 1.4 })
        Text(host.name).fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (host.removed) Text('已移除').fontSize(10).fontColor($r('app.color.text_muted'))
        if (unread > 0) this.unreadCount(unread)
        WorkbenchIcon({ name: this.navigation.collapsedHostIds.includes(host.id) ? 'chevron-right' : 'chevron-down',
          iconSize: 12, strokeWidth: 1.4, color: $r('app.color.text_muted') })
      }.width('100%')
    }.id('machine-group-' + host.id).width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      .padding({ left: 10, right: 8, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs }).borderRadius(6)
      .margin({ top: this.rows[0]?.group?.id === host.id ? 0 : 8 }).backgroundColor(Color.Transparent)
      .accessibilityText(host.name + this.unreadDescription(unread) + (this.navigation.collapsedHostIds.includes(host.id) ? '，已收起，点击展开项目' : '，已展开，点击收起项目') + '，长按管理机器')
      .onClick(() => this.onToggleHost(host.id))
      .gesture(LongPressGesture({ repeat: false }).onAction(() => this.onManageHost(host)))
  }

  @Builder private projectRow(project: ProjectProfile, host: HostProfile, unread: number) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 8 }) {
        WorkbenchIcon({ name: this.navigation.collapsedProjectIds.includes(project.id) ? 'folder' : 'folder-open',
          iconSize: 14, strokeWidth: 1.4 })
        Text(project.name).fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (unread > 0) this.unreadCount(unread)
      }.width('100%')
    }.id('project-group-' + project.id).constraintSize({ minHeight: ComponentMetrics.touchSize }).width('100%')
      .padding({ left: 24, right: 8, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs }).borderRadius(6)
      .backgroundColor(Color.Transparent).accessibilityText(project.name + this.unreadDescription(unread) + '，机器：' + host.name +
        (host.removed ? '，连接已移除' : '') + '，' + (project.locations[0]?.directory ?? '待配置') +
        (this.navigation.collapsedProjectIds.includes(project.id) ?
          '，已收起，点击展开会话，长按管理项目' : '，已展开，点击收起会话，长按管理项目'))
      .onClick(() => this.onToggleProject(project.id))
      .gesture(LongPressGesture({ repeat: false }).onAction(() => this.onManageProject(project)))
  }

  @Builder private taskRow(task: TaskSession, context: string, shortcut: ProjectSessionShortcut) {
    Row() {
      if (shortcut === 'pinned') {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          WorkbenchIcon({ name: 'pin', iconSize: 14, strokeWidth: 1.4 })
        }.id('session-unpin-' + task.id).width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .enabled(!this.actionBusy).accessibilityText('取消置顶：' + task.title)
          .onClick(() => { this.scroller.closeAllSwipeActions(); this.onTogglePin(task); })
      }
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Row({ space: 8 }) {
          if (!shortcut && task.scope === 'global') WorkbenchIcon({ name: 'chat', iconSize: 14, strokeWidth: 1.4 })
          Column({ space: ComponentMetrics.spaceXs }) {
            Text(task.title).fontSize(shortcut ? ComponentMetrics.typeBody : 13).fontColor($r('app.color.text_primary')).fontWeight(FontWeight.Normal)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            if (shortcut) Text(context).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          if (task.pinned && shortcut !== 'pinned') WorkbenchIcon({ name: 'pin', iconSize: 12, strokeWidth: 1.4 })
          if (this.activity(task) !== 'idle' || task.unreadReplyId) {
            SessionActivityBadge({ state: this.activity(task), unread: !!task.unreadReplyId })
          }
        }.width('100%')
      }.id((shortcut ? shortcut + '-' : '') + 'task-session-' + task.id).layoutWeight(1)
        .constraintSize({ minHeight: shortcut ? ComponentMetrics.touchSize + ComponentMetrics.spaceMd : ComponentMetrics.touchSize })
        .padding({ left: shortcut === 'pinned' ? 0 : shortcut ? ComponentMetrics.spaceSm : task.scope === 'global' ? 10 : 46,
          right: ComponentMetrics.spaceSm, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
        .backgroundColor(Color.Transparent)
        .accessibilityText(task.title + (shortcut ? '，' + context : '') + (task.pinned ? '，已置顶' : '') +
          (task.id === this.selectedTaskId ? '，当前会话' : '') + this.statusDescription(task) + '，左滑可归档或置顶，长按管理')
        .onClick(() => { this.scroller.closeAllSwipeActions(); this.onSelectTask(task, shortcut); })
        .gesture(LongPressGesture({ repeat: false }).onAction(() => this.onManageTask(task)))
    }.width('100%').constraintSize({ minHeight: shortcut ? ComponentMetrics.touchSize + ComponentMetrics.spaceMd : ComponentMetrics.touchSize })
      .borderRadius(ComponentMetrics.chipRadius)
      .backgroundColor(task.id === this.selectedTaskId ? $r('app.color.navigation_selected') : $r('app.color.sidebar_background'))
  }

  @Builder private taskActions(task: TaskSession, shortcut: ProjectSessionShortcut) {
    Row({ space: 2 }) {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Column({ space: 2 }) {
          WorkbenchIcon({ name: task.pinned ? 'unpin' : 'pin', iconSize: 15, strokeWidth: 1.4 })
          Text(task.pinned ? '取消置顶' : '置顶').fontSize(10).fontColor($r('app.color.text_secondary'))
        }
      }.id((shortcut ? shortcut + '-' : '') + 'session-swipe-pin-' + task.id).width(60)
        .constraintSize({ minHeight: shortcut ? ComponentMetrics.touchSize + ComponentMetrics.spaceMd : ComponentMetrics.touchSize }).padding(0).borderRadius(6)
        .backgroundColor($r('app.color.component_highlight')).enabled(!this.actionBusy)
        .accessibilityText(task.pinned ? '取消置顶' : '置顶会话')
        .onClick(() => { this.scroller.closeAllSwipeActions(); this.onTogglePin(task); })
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Column({ space: 2 }) {
          WorkbenchIcon({ name: 'archive', iconSize: 15, strokeWidth: 1.4 })
          Text('归档').fontSize(10).fontColor($r('app.color.text_secondary'))
        }
      }.id((shortcut ? shortcut + '-' : '') + 'session-swipe-archive-' + task.id).width(52)
        .constraintSize({ minHeight: shortcut ? ComponentMetrics.touchSize + ComponentMetrics.spaceMd : ComponentMetrics.touchSize }).padding(0).borderRadius(6)
        .backgroundColor($r('app.color.component_inset')).enabled(!this.actionBusy)
        .accessibilityText('归档会话')
        .onClick(() => { this.scroller.closeAllSwipeActions(); this.onArchiveTask(task); })
    }.constraintSize({ minHeight: shortcut ? ComponentMetrics.touchSize + ComponentMetrics.spaceMd : ComponentMetrics.touchSize })
      .padding({ left: ComponentMetrics.spaceXs })
  }

  build() {
    List({ scroller: this.scroller, space: 0 }) {
      ForEach(this.rows, (row: ProjectNavigationRow) => {
        if ((row.kind === 'task' || row.kind === 'pinned-task' || row.kind === 'recent-task' || row.kind === 'active-task') && row.task) {
          ListItem() {
            this.taskRow(row.task, row.task.scope === 'global' ? '全局会话' :
              (row.group?.host.name ?? '已移除的机器') + (row.group?.host.removed ? '（已移除）' : '') + ' · ' +
                (row.project?.name ?? row.task.project), this.shortcut(row))
          }.width('100%').swipeAction({ end: () => { this.taskActions(row.task!, this.shortcut(row)) }, edgeEffect: SwipeEdgeEffect.None })
        } else ListItem() {
          if (row.kind === 'active') this.sectionRow('active', '进行中 · ' + (row.count ?? 0))
          else if (row.kind === 'recent') this.sectionRow('recent', '最近会话')
          else if (row.kind === 'recent-empty') {
            Text('打开或发送会话后显示在这里').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
              .width('100%').constraintSize({ minHeight: ComponentMetrics.spaceSection }).textAlign(TextAlign.Start)
              .padding({ left: ComponentMetrics.spaceLg, right: ComponentMetrics.spaceSm, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
          }
          else if (row.kind === 'pinned') this.pinnedRow()
          else if (row.kind === 'pinned-empty') {
            Text('左滑会话即可置顶').fontSize(11).fontColor($r('app.color.text_muted'))
              .width('100%').height(32).textAlign(TextAlign.Start).padding({ left: 32 })
          }
          else if (row.kind === 'remote') this.sectionRow('remote', '远程机器', row.unreadCount ?? 0)
          else if (row.kind === 'global') this.sectionRow('global', '全局会话', row.unreadCount ?? 0)
          else if (row.kind === 'separator') {
            Divider().strokeWidth(0.5).color($r('app.color.component_border')).opacity(0.55)
              .margin({ left: 10, right: 8, top: 8, bottom: 8 })
          }
          else if (row.kind === 'host' && row.group) this.hostRow(row.group.host, row.unreadCount ?? 0)
          else if (row.kind === 'project' && row.project && row.group) this.projectRow(row.project, row.group.host, row.unreadCount ?? 0)
          else Text(row.project ? '暂无会话' : '暂无项目').fontSize(11).fontColor($r('app.color.text_muted'))
            .width('100%').height(32).textAlign(TextAlign.Start).padding({ left: row.project ? 46 : 24 })
        }.width('100%')
      }, (row: ProjectNavigationRow) => row.id)
    }.id('project-navigation-tree').width('100%').height('100%').padding({ left: 8, right: 8, top: 4, bottom: 8 })
      .scrollBar(BarState.Auto).scrollBarWidth(3).onAppear(() => this.revealSelection())
  }
}
