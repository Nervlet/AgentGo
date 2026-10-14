import { localized } from '../../../shared/i18n/Localization';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession, taskDisplayTitle, ProjectNavigationState } from '../../../core/workspace/WorkbenchModels';
import { ProjectNavigationRow, ProjectSessionShortcut } from '../model/ProjectNavigation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { SessionActivityEntry, SessionActivityState, taskActivity, activityDescription } from '../../../core/workspace/SessionActivity';
import { SessionActivityBadge } from './SessionActivityBadge';

interface NavigationRowBinding {
  id: string;
  row?: ProjectNavigationRow;
}

/** Machine → project → session. Stable row keys preserve the tree's scroll position. */
@Component
export struct ProjectNavigation {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  private taskTitle(task: TaskSession): string { this.appLanguageRevision; return taskDisplayTitle(task); }

  @Prop @Watch('invalidateRows') rows: ProjectNavigationRow[] = [];
  @Prop navigation: ProjectNavigationState = { collapsedHostIds: [], collapsedProjectIds: [] };
  @Prop selectedTaskId: string = '';
  @Prop actionBusy: boolean = false;
  @Prop activities: SessionActivityEntry[] = [];
  @Prop @Watch('revealSelection') revealId: string = '';
  scroller: ListScroller = new ListScroller();
  onRevealHandled: (id: string) => void = (_id: string): void => {};
  onToggleHost: (id: string) => void = (_id: string): void => {};
  onTogglePinned: () => void = (): void => {};
  onToggleSection: (section: 'remote' | 'global' | 'recent') => void = (_section: 'remote' | 'global' | 'recent'): void => {};
  onManageHost: (host: HostProfile) => void = (_host: HostProfile): void => {};
  onToggleProject: (id: string) => void = (_id: string): void => {};
  onManageProject: (project: ProjectProfile) => void = (_project: ProjectProfile): void => {};
  onManageTask: (task: TaskSession) => void = (_task: TaskSession): void => {};
  onSelectTask: (task: TaskSession, shortcut: ProjectSessionShortcut) => void = (_task: TaskSession, _shortcut: ProjectSessionShortcut): void => {};
  onArchiveTask: (task: TaskSession) => void = (_task: TaskSession): void => {};
  onSetPinned: (task: TaskSession, pinned: boolean) => void = (_task: TaskSession, _pinned: boolean): void => {};
  private revealTimer: number = -1;
  private indexedRows?: ProjectNavigationRow[];
  private rowIndex: Map<string, ProjectNavigationRow> = new Map<string, ProjectNavigationRow>();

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
  private sectionCollapsed(section: 'remote' | 'global' | 'recent'): boolean {
    if (section === 'recent') return this.navigation.recentCollapsed === true;
    return section === 'remote' ? this.navigation.remoteCollapsed === true : this.navigation.globalCollapsed === true;
  }

  private shortcut(row: ProjectNavigationRow | undefined): ProjectSessionShortcut {
    return row?.kind === 'recent-task' ? 'recent' : row?.kind === 'pinned-task' ? 'pinned' : '';
  }

  // ForEach retains keyed rows. Read the current @Prop inside each builder's binding,
  // rather than capturing a task object which an immutable workbench update replaces.
  private invalidateRows(): void { this.indexedRows = undefined; this.rowIndex.clear(); }
  private currentRow(id: string): ProjectNavigationRow | undefined {
    const rows = this.rows; // Always read the observed property, including cache hits.
    if (this.indexedRows !== rows) {
      this.rowIndex.clear();
      rows.forEach((row: ProjectNavigationRow) => this.rowIndex.set(row.id, row));
      this.indexedRows = rows;
    }
    return this.rowIndex.get(id);
  }
  private taskContext(row: ProjectNavigationRow | undefined): string {
    if (!row?.task) return '';
    if (row.task.scope === 'global') return this.localized($r('app.string.chat_global_chat'));
    return (row.group?.host.name ?? this.localized($r('app.string.chat_removed_host'))) + (row.group?.host.removed ? this.localized($r('app.string.chat_removed')) : '') + ' · ' +
      (row.project?.name ?? row.task.project);
  }
  private taskAction(id: string, action: string): void {
    const row = this.currentRow(id), task = row?.task;
    if (!task || task.archived) return;
    if (this.actionBusy && (action === 'pin' || action === 'unpin' || action === 'archive')) return;
    try { this.scroller.closeAllSwipeActions(); } catch (_) { /* The list can detach while folding. */ }
    if (action === 'pin' || action === 'unpin') this.onSetPinned(task, action === 'unpin' ? false : !task.pinned);
    else if (action === 'archive') this.onArchiveTask(task);
    else if (action === 'select') this.onSelectTask(task, this.shortcut(row));
    else if (action === 'manage') this.onManageTask(task);
  }

  private activity(task: TaskSession): SessionActivityState { return taskActivity(task, this.activities); }
  private statusDescription(task: TaskSession): string {
    this.appLanguageRevision;
    const value = activityDescription(this.activity(task), !!task.unreadReplyId);
    return value ? ', ' + value : '';
  }

  private unreadDescription(count: number): string { return count > 0 ? this.localized($r('app.string.chat_unread_reply_count'), count) : ''; }
  @Builder private unreadCount(count: number) {
    Text(this.localized($r('app.string.chat_new_reply_count'), count)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.accent_color'))
      .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: ComponentMetrics.touchSize * 2 })
      .flexShrink(0).accessibilityLevel('no')
  }

  @Builder private sectionRow(section: 'remote' | 'global' | 'recent', label: Resource, unread: number = 0) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 8 }) {
        Text(this.localized(label)).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_muted')).layoutWeight(1)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (unread > 0) this.unreadCount(unread)
        WorkbenchIcon({ name: this.sectionCollapsed(section) ? 'chevron-right' : 'chevron-down',
          iconSize: 12, strokeWidth: 1.4, color: $r('app.color.text_muted') })
      }.width('100%')
    }.id(section === 'remote' ? 'remote-machines' : section + '-sessions').constraintSize({ minHeight: ComponentMetrics.touchSize }).width('100%')
      .padding({ left: 10, right: 8, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs }).borderRadius(6).backgroundColor(Color.Transparent)
      .accessibilityText(this.localized(label) + this.unreadDescription(unread) + (this.sectionCollapsed(section) ? this.localized($r('app.string.chat_collapsed_tap_to_expand')) : this.localized($r('app.string.chat_expanded_tap_to_collapse'))))
      .onClick(() => this.onToggleSection(section))
  }

  private pinnedCount(): number {
    return this.rows.find((row: ProjectNavigationRow) => row.kind === 'pinned')?.count ?? 0;
  }

  @Builder private pinnedRow() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 8 }) {
        Text($r('app.string.chat_pinned')).fontSize(11).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_muted')).layoutWeight(1)
        Text(this.pinnedCount().toString()).fontSize(11).fontColor($r('app.color.text_muted'))
        WorkbenchIcon({ name: this.navigation.pinnedCollapsed ? 'chevron-right' : 'chevron-down',
          iconSize: 12, strokeWidth: 1.4, color: $r('app.color.text_muted') })
      }.width('100%')
    }.id('sidebar-pinned').height(44).width('100%').padding({ left: 10, right: 8 }).borderRadius(6)
      .backgroundColor(Color.Transparent)
      .accessibilityText(this.localized($r('app.string.chat_pinned_chat_count'), this.pinnedCount()) + (this.navigation.pinnedCollapsed ? this.localized($r('app.string.chat_collapsed_tap_to_expand_389')) : this.localized($r('app.string.chat_expanded_tap_to_collapse_390'))))
      .onClick(() => this.onTogglePinned())
  }

  @Builder private hostRow(host: HostProfile, unread: number) {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      Row({ space: 8 }) {
        WorkbenchIcon({ name: this.navigation.collapsedHostIds.includes(host.id) ? 'server-collapsed' : 'server',
          iconSize: 15, strokeWidth: 1.4 })
        Text(host.name).fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (host.removed) Text($r('app.string.chat_removed_391')).fontSize(10).fontColor($r('app.color.text_muted'))
        if (unread > 0) this.unreadCount(unread)
        WorkbenchIcon({ name: this.navigation.collapsedHostIds.includes(host.id) ? 'chevron-right' : 'chevron-down',
          iconSize: 12, strokeWidth: 1.4, color: $r('app.color.text_muted') })
      }.width('100%')
    }.id('machine-group-' + host.id).width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      .padding({ left: 10, right: 8, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs }).borderRadius(6)
      .margin({ top: this.rows[0]?.group?.id === host.id ? 0 : 8 }).backgroundColor(Color.Transparent)
      .accessibilityText(host.name + this.unreadDescription(unread) + (this.navigation.collapsedHostIds.includes(host.id) ? this.localized($r('app.string.chat_collapsed_tap_to_expand_projects')) : this.localized($r('app.string.chat_expanded_tap_to_collapse_projects'))) + this.localized($r('app.string.chat_long_press_to_manage_host')))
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
      .backgroundColor(Color.Transparent).accessibilityText(project.name + this.unreadDescription(unread) + this.localized($r('app.string.chat_host')) + host.name +
        (host.removed ? this.localized($r('app.string.chat_connection_removed')) : '') + ', ' + (project.locations[0]?.directory ?? this.localized($r('app.string.chat_not_configured_397'))) +
        (this.navigation.collapsedProjectIds.includes(project.id) ?
          this.localized($r('app.string.chat_collapsed_tap_to_expand_chats_long_press_to_manage_project')) : this.localized($r('app.string.chat_expanded_tap_to_collapse_chats_long_press_to_manage_project'))))
      .onClick(() => this.onToggleProject(project.id))
      .gesture(LongPressGesture({ repeat: false }).onAction(() => this.onManageProject(project)))
  }

  @Builder private taskRow($$: NavigationRowBinding) {
    if ($$.row?.task) {
      Row() {
        if (this.shortcut($$.row) === 'pinned') {
          Button({ type: ButtonType.Normal, stateEffect: false }) {
            WorkbenchIcon({ name: 'unpin', iconSize: ComponentMetrics.iconInline, strokeWidth: 1.4 })
          }.id('session-unpin-' + $$.row.task.id).width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize)
            .padding(0).backgroundColor(Color.Transparent).enabled(!this.actionBusy)
            .accessibilityText(this.localized($r('app.string.chat_unpin_named'), this.taskTitle($$.row.task))).onClick(() => this.taskAction($$.id, 'unpin'))
        }
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row({ space: ComponentMetrics.spaceSm }) {
            if (!this.shortcut($$.row) && $$.row.task.scope === 'global') WorkbenchIcon({ name: 'chat', iconSize: 14, strokeWidth: 1.4 })
            Column({ space: ComponentMetrics.spaceXs }) {
              Text(this.taskTitle($$.row.task)).fontSize(this.shortcut($$.row) ? ComponentMetrics.typeBody : 13)
                .fontColor($r('app.color.text_primary')).fontWeight(FontWeight.Normal)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
              if (this.shortcut($$.row)) Text(this.taskContext($$.row)).fontSize(ComponentMetrics.typeCaption)
                .fontColor($r('app.color.text_muted')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            if ($$.row.task.pinned && this.shortcut($$.row) !== 'pinned') WorkbenchIcon({ name: 'pin', iconSize: 12, strokeWidth: 1.4 })
            if (this.activity($$.row.task) !== 'idle' || $$.row.task.unreadReplyId) {
              SessionActivityBadge({ state: this.activity($$.row.task), unread: !!$$.row.task.unreadReplyId })
            }
          }.width('100%')
        }.id((this.shortcut($$.row) ? this.shortcut($$.row) + '-' : '') + 'task-session-' + $$.row.task.id).layoutWeight(1)
          .constraintSize({ minHeight: this.shortcut($$.row) ? ComponentMetrics.touchSize + ComponentMetrics.spaceMd : ComponentMetrics.touchSize })
          .padding({ left: this.shortcut($$.row) === 'pinned' ? 0 : this.shortcut($$.row) ? ComponentMetrics.spaceSm : $$.row.task.scope === 'global' ? 10 : 46,
            right: ComponentMetrics.spaceSm, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
          .backgroundColor(Color.Transparent)
          .accessibilityText(this.taskTitle($$.row.task) + (this.shortcut($$.row) ? ', ' + this.taskContext($$.row) : '') + ($$.row.task.pinned ? this.localized($r('app.string.chat_pinned_401')) : '') +
            ($$.row.task.id === this.selectedTaskId ? this.localized($r('app.string.chat_current_chat')) : '') + this.statusDescription($$.row.task) + this.localized($r('app.string.chat_swipe_left_to_archive_or_pin_long_press_to_manage')))
          .onClick(() => this.taskAction($$.id, 'select'))
          .gesture(LongPressGesture({ repeat: false }).onAction(() => this.taskAction($$.id, 'manage')))
      }.width('100%').constraintSize({ minHeight: this.shortcut($$.row) ? ComponentMetrics.touchSize + ComponentMetrics.spaceMd : ComponentMetrics.touchSize })
        .borderRadius(ComponentMetrics.chipRadius)
        .backgroundColor($$.row.task.id === this.selectedTaskId ? $r('app.color.navigation_selected') : $r('app.color.sidebar_background'))
    }
  }

  @Builder private taskActions($$: NavigationRowBinding) {
    if ($$.row?.task) {
      Row({ space: 2 }) {
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Column({ space: 2 }) {
            WorkbenchIcon({ name: $$.row.task.pinned ? 'unpin' : 'pin', iconSize: ComponentMetrics.iconInline, strokeWidth: 1.4 })
            Text($$.row.task.pinned ? this.localized($r('app.string.chat_unpin_404')) : this.localized($r('app.string.chat_pin'))).fontSize(10).fontColor($r('app.color.text_secondary'))
          }
        }.id((this.shortcut($$.row) ? this.shortcut($$.row) + '-' : '') + 'session-swipe-pin-' + $$.row.task.id).width(60)
          .constraintSize({ minHeight: this.shortcut($$.row) ? ComponentMetrics.touchSize + ComponentMetrics.spaceMd : ComponentMetrics.touchSize }).padding(0).borderRadius(6)
          .backgroundColor($r('app.color.component_highlight')).enabled(!this.actionBusy)
          .accessibilityText($$.row.task.pinned ? this.localized($r('app.string.chat_unpin_404')) : this.localized($r('app.string.chat_pin_chat'))).onClick(() => this.taskAction($$.id, 'pin'))
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Column({ space: 2 }) {
            WorkbenchIcon({ name: 'archive', iconSize: 15, strokeWidth: 1.4 })
            Text($r('app.string.chat_archive')).fontSize(10).fontColor($r('app.color.text_secondary'))
          }
        }.id((this.shortcut($$.row) ? this.shortcut($$.row) + '-' : '') + 'session-swipe-archive-' + $$.row.task.id).width(52)
          .constraintSize({ minHeight: this.shortcut($$.row) ? ComponentMetrics.touchSize + ComponentMetrics.spaceMd : ComponentMetrics.touchSize }).padding(0).borderRadius(6)
          .backgroundColor($r('app.color.component_inset')).enabled(!this.actionBusy)
          .accessibilityText(this.localized($r('app.string.chat_archive_chat'))).onClick(() => this.taskAction($$.id, 'archive'))
      }.constraintSize({ minHeight: this.shortcut($$.row) ? ComponentMetrics.touchSize + ComponentMetrics.spaceMd : ComponentMetrics.touchSize })
        .padding({ left: ComponentMetrics.spaceXs })
    }
  }

  // The swipe callback itself is not a builder call site. Create its live $$ binding here.
  @Builder private taskSwipeActions(id: string) {
    this.taskActions({ id, row: this.currentRow(id) })
  }

  build() {
    List({ scroller: this.scroller, space: 0 }) {
      ForEach(this.rows, (row: ProjectNavigationRow) => {
        if ((row.kind === 'task' || row.kind === 'pinned-task' || row.kind === 'recent-task') && row.task) {
          ListItem() {
            this.taskRow({ id: row.id, row: this.currentRow(row.id) })
          }.width('100%').swipeAction({ end: () => { this.taskSwipeActions(row.id) }, edgeEffect: SwipeEdgeEffect.None })
        } else ListItem() {
          if (row.kind === 'recent') this.sectionRow('recent', $r('app.string.chat_recent_chats'))
          else if (row.kind === 'recent-empty') {
            Text($r('app.string.chat_chats_appear_here_after_opening_or_sending_a_message')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
              .width('100%').constraintSize({ minHeight: ComponentMetrics.spaceSection }).textAlign(TextAlign.Start)
              .padding({ left: ComponentMetrics.spaceLg, right: ComponentMetrics.spaceSm, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
          }
          else if (row.kind === 'pinned') this.pinnedRow()
          else if (row.kind === 'pinned-empty') {
            Text($r('app.string.chat_swipe_left_on_a_chat_to_pin_it')).fontSize(11).fontColor($r('app.color.text_muted'))
              .width('100%').height(32).textAlign(TextAlign.Start).padding({ left: 32 })
          }
          else if (row.kind === 'remote') this.sectionRow('remote', $r('app.string.chat_remote_hosts'), row.unreadCount ?? 0)
          else if (row.kind === 'global') this.sectionRow('global', $r('app.string.chat_global_chat'), row.unreadCount ?? 0)
          else if (row.kind === 'separator') {
            Divider().strokeWidth(0.5).color($r('app.color.component_border')).opacity(0.55)
              .margin({ left: 10, right: 8, top: 8, bottom: 8 })
          }
          else if (row.kind === 'host' && row.group) this.hostRow(row.group.host, row.unreadCount ?? 0)
          else if (row.kind === 'project' && row.project && row.group) this.projectRow(row.project, row.group.host, row.unreadCount ?? 0)
          else Text(row.project ? this.localized($r('app.string.chat_no_chats_yet')) : this.localized($r('app.string.chat_no_projects_yet'))).fontSize(11).fontColor($r('app.color.text_muted'))
            .width('100%').height(32).textAlign(TextAlign.Start).padding({ left: row.project ? 46 : 24 })
        }.width('100%')
      }, (row: ProjectNavigationRow) => row.id)
    }.id('project-navigation-tree').width('100%').height('100%').padding({ left: 8, right: 8, top: 4, bottom: 8 })
      .scrollBar(BarState.Auto).scrollBarWidth(3).onAppear(() => this.revealSelection())
  }
}
