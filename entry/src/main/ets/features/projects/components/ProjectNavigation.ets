import { localized } from '../../../shared/i18n/Localization';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession, taskDisplayTitle, ProjectNavigationState } from '../../../core/workspace/WorkbenchModels';
import { ProjectNavigationRow, ProjectSessionShortcut } from '../model/ProjectNavigation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { IconButton } from '../../../shared/components/IconButton';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { SessionActivityEntry, SessionActivityState, taskActivity, activityDescription } from '../../../core/workspace/SessionActivity';
import { SessionActivityBadge } from './SessionActivityBadge';
import { SessionAvatar } from '../../../shared/components/SessionAvatar';
import { sessionAvatarLabel, sessionAvatarTone } from '../../../shared/model/SessionAvatar';
import { WindowChrome, emptyWindowChrome } from '../../../shared/model/WindowChrome';

interface NavigationRowBinding {
  id: string;
  row?: ProjectNavigationRow;
}

/** Machine → project → session. Stable row keys preserve the tree's scroll position. */
@Component
export struct ProjectNavigation {
  @StorageProp('workbenchWindowChrome') private windowChrome: WindowChrome = emptyWindowChrome();
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentBackground') private accentBackground: string = '#E9EEFC';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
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
  onOpenTerminal: (host: HostProfile) => void = (_host: HostProfile): void => {};
  onToggleProject: (id: string) => void = (_id: string): void => {};
  onNewChatInProject: (project: ProjectProfile) => void = (_project: ProjectProfile): void => {};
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

  private taskSelected(row: ProjectNavigationRow | undefined): boolean {
    return !!row?.task && row.task.id === this.selectedTaskId;
  }
  private taskContentInset(row: ProjectNavigationRow | undefined): number {
    return this.shortcut(row) || row?.task?.scope === 'global' ? 12 : 26;
  }
  /** The selected card starts at the content indent, not at the row edge. */
  private taskCardInset(row: ProjectNavigationRow | undefined): number {
    return Math.max(0, this.taskContentInset(row) - 16);
  }
  private taskBarInset(row: ProjectNavigationRow | undefined): number {
    return Math.max(4, this.taskContentInset(row) - 10);
  }
  /** Tree sessions are single-line; shortcut lists keep the context line. */
  private compactTask(row: ProjectNavigationRow | undefined): boolean { return row?.kind === 'task'; }
  private taskCardHeight(row: ProjectNavigationRow | undefined): number {
    return this.compactTask(row) ? (this.windowChrome.enabled ? ComponentMetrics.touchSize : 48) : 56;
  }
  private taskAvatarSize(row: ProjectNavigationRow): number {
    if (!this.windowChrome.enabled) return 32;
    return this.compactTask(row) ? ComponentMetrics.navigationSessionAvatarSize : ComponentMetrics.navigationShortcutAvatarSize;
  }
  /** Device-local recency: time today, then yesterday, then a short date. */
  private taskTime(task: TaskSession): string {
    this.appLanguageRevision;
    const at = task.lastMessageAt ?? task.agentRunStartedAt ?? 0;
    if (!at) return '';
    const date = new Date(at);
    const now = new Date();
    const day = (value: Date): number => new Date(value.getFullYear(), value.getMonth(), value.getDate()).getTime();
    const days = Math.round((day(now) - day(date)) / 86400000);
    if (days <= 0) return date.getHours().toString().padStart(2, '0') + ':' + date.getMinutes().toString().padStart(2, '0');
    if (days === 1) return this.localized($r('app.string.chat_session_time_yesterday'));
    if (date.getFullYear() === now.getFullYear()) return this.localized($r('app.string.chat_session_date'), date.getMonth() + 1, date.getDate());
    return this.localized($r('app.string.chat_session_date_year'), date.getFullYear(), date.getMonth() + 1, date.getDate());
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
  /** Visible context leads with the project, so truncation trims the host rather than the project. */
  private taskContextLine(row: ProjectNavigationRow | undefined): string {
    if (!row?.task || row.task.scope === 'global') return this.taskContext(row);
    return (row.project?.name ?? row.task.project) + ' · ' + (row.group?.host.name ?? this.localized($r('app.string.chat_removed_host'))) +
      (row.group?.host.removed ? this.localized($r('app.string.chat_removed')) : '');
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

  private avatarKey(row: ProjectNavigationRow): string {
    return (row.project?.id ?? '') + ':' + (row.task?.id ?? '');
  }
  @Builder private taskAvatar(row: ProjectNavigationRow) {
    SessionAvatar({ label: sessionAvatarLabel(row.task ? this.taskTitle(row.task) : ''),
      tone: sessionAvatarTone(this.avatarKey(row)), avatarSize: this.taskAvatarSize(row), selected: this.taskSelected(row) })
  }

  /** Numeric summaries stay compact; the owning row carries the full accessible description. */
  @Builder private unreadPill(count: number) {
    Row() {
      Text(count.toString()).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor(this.accentContent)
        .maxLines(1).textAlign(TextAlign.Center)
    }.constraintSize({ minWidth: ComponentMetrics.lineCaption, minHeight: ComponentMetrics.lineCaption })
      .padding({ left: 5, right: 5 }).borderRadius(ComponentMetrics.lineCaption / 2)
      .backgroundColor(this.accent).justifyContent(FlexAlign.Center).flexShrink(0).accessibilityLevel('no')
  }

  @Builder private sectionRow(section: 'remote' | 'global' | 'recent', label: Resource, unread: number = 0) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: 6 }) {
        Text(this.localized(label)).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).letterSpacing(0.4)
          .fontColor($r('app.color.text_muted')).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (unread > 0) this.unreadPill(unread)
        WorkbenchIcon({ name: this.sectionCollapsed(section) ? 'chevron-right' : 'chevron-down',
          iconSize: 14, strokeWidth: 1.6, color: $r('app.color.text_muted') })
      }.width('100%')
    }.id(section === 'remote' ? 'remote-machines' : section + '-sessions').constraintSize({ minHeight: ComponentMetrics.touchSize }).width('100%')
      .padding({ left: 10, right: 8, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
      .borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent)
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityText(this.localized(label) + this.unreadDescription(unread) + (this.sectionCollapsed(section) ? this.localized($r('app.string.chat_collapsed_tap_to_expand')) : this.localized($r('app.string.chat_expanded_tap_to_collapse'))))
      .onClick(() => this.onToggleSection(section))
  }

  private pinnedCount(): number {
    return this.rows.find((row: ProjectNavigationRow) => row.kind === 'pinned')?.count ?? 0;
  }

  @Builder private pinnedRow() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: 6 }) {
        Text($r('app.string.chat_pinned')).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_muted')).layoutWeight(1)
        WorkbenchIcon({ name: this.navigation.pinnedCollapsed ? 'chevron-right' : 'chevron-down',
          iconSize: 14, strokeWidth: 1.6, color: $r('app.color.text_muted') })
      }.width('100%')
    }.id('sidebar-pinned').constraintSize({ minHeight: ComponentMetrics.touchSize }).width('100%')
      .margin({ top: ComponentMetrics.spaceSm })
      .padding({ left: 10, right: 8, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
      .borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent)
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityText(this.localized($r('app.string.chat_pinned_chat_count'), this.pinnedCount()) + (this.navigation.pinnedCollapsed ? this.localized($r('app.string.chat_collapsed_tap_to_expand_389')) : this.localized($r('app.string.chat_expanded_tap_to_collapse_390'))))
      .onClick(() => this.onTogglePinned())
  }

  private hostActionLabel(host: HostProfile, unread: number): string {
    const scope = host.localEnvironment ? ', ' + this.localized($r('app.string.settings_only_this_device')) : '';
    if (host.localEnvironment === 'hishell' && !host.removed)
      return host.name + scope + ', ' + this.localized($r('app.string.settings_open_ssh_terminal'));
    const disclosure = this.navigation.collapsedHostIds.includes(host.id) ? $r('app.string.chat_collapsed_tap_to_expand_projects') :
      $r('app.string.chat_expanded_tap_to_collapse_projects');
    return host.name + scope + this.unreadDescription(unread) + this.localized(disclosure) +
      this.localized($r('app.string.chat_long_press_for_more_actions'));
  }

  @Builder private hostRow(host: HostProfile, unread: number) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: 8 }) {
        WorkbenchIcon({ name: host.localEnvironment === 'hishell' ? 'terminal' : 'server',
          iconSize: 16, strokeWidth: 1.6, color: $r('app.color.text_muted') })
        Text(host.name).fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (host.removed) Text($r('app.string.chat_removed_391')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
        else if (host.localEnvironment) Text($r('app.string.settings_only_this_device')).fontSize(ComponentMetrics.typeCaption)
          .fontColor($r('app.color.text_muted'))
        if (unread > 0) this.unreadPill(unread)
        if (host.localEnvironment !== 'hishell' || host.removed)
          WorkbenchIcon({ name: this.navigation.collapsedHostIds.includes(host.id) ? 'chevron-right' : 'chevron-down',
            iconSize: 14, strokeWidth: 1.6, color: $r('app.color.text_muted') })
      }.width('100%')
    }.id('machine-group-' + host.id).width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      .margin({ top: ComponentMetrics.spaceXs })
      .padding({ left: 10, right: 8, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
      .borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent)
      .hoverEffect(HoverEffect.Highlight)
      .accessibilityText(this.hostActionLabel(host, unread))
      .onClick(() => { if (host.localEnvironment === 'hishell' && !host.removed) this.onOpenTerminal(host); else this.onToggleHost(host.id); })
      .bindContextMenu(this.hostMenu(host), ResponseType.LongPress)
  }

  // Removed connections keep their history in the tree but can no longer be edited.
  @Builder private hostMenu(host: HostProfile) {
    Menu() {
      MenuItem({ content: this.localized($r('app.string.settings_edit_connection_604')) }).id('machine-menu-manage-' + host.id)
        .constraintSize({ minHeight: ComponentMetrics.touchSize }).enabled(!host.removed)
        .onClick(() => this.onManageHost(host))
    }
  }

  @Builder private projectMenu(project: ProjectProfile) {
    Menu() {
      MenuItem({ content: this.localized($r('app.string.app_new_session_105')) }).id('project-menu-new-chat-' + project.id)
        .constraintSize({ minHeight: ComponentMetrics.touchSize }).onClick(() => this.onNewChatInProject(project))
      MenuItem({ content: this.localized($r('app.string.chat_manage_project')) }).id('project-menu-manage-' + project.id)
        .constraintSize({ minHeight: ComponentMetrics.touchSize }).onClick(() => this.onManageProject(project))
    }
  }

  @Builder private projectRow(project: ProjectProfile, host: HostProfile, unread: number) {
    Row() {
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        Row({ space: 8 }) {
          WorkbenchIcon({ name: this.navigation.collapsedProjectIds.includes(project.id) ? 'folder' : 'folder-open',
            iconSize: 15, strokeWidth: 1.6, color: $r('app.color.text_muted') })
          Text(project.name).fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
            .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (unread > 0) this.unreadPill(unread)
        }.width('100%')
      }.id('project-group-' + project.id).layoutWeight(1).constraintSize({ minHeight: ComponentMetrics.touchSize })
        .padding({ left: 22, right: this.navigation.collapsedProjectIds.includes(project.id) ? 10 : 2,
          top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
        .borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent)
        .hoverEffect(HoverEffect.Highlight)
        .accessibilityText(project.name + this.unreadDescription(unread) + this.localized($r('app.string.chat_host')) + host.name +
          (host.removed ? this.localized($r('app.string.chat_connection_removed')) : '') + ', ' + (project.locations[0]?.directory ?? this.localized($r('app.string.chat_not_configured_397'))) +
          (this.navigation.collapsedProjectIds.includes(project.id) ?
            this.localized($r('app.string.chat_collapsed_tap_to_expand_chats_long_press_for_actions')) : this.localized($r('app.string.chat_expanded_tap_to_collapse_chats_long_press_for_actions'))))
        .onClick(() => this.onToggleProject(project.id))
        .bindContextMenu(this.projectMenu(project), ResponseType.LongPress)
      // Only expanded projects offer a new chat, so the tree is not a column of identical buttons.
      if (!this.navigation.collapsedProjectIds.includes(project.id)) {
        IconButton({ buttonId: 'project-new-chat-' + project.id, icon: 'plus', iconSize: ComponentMetrics.iconInline,
          color: $r('app.color.text_muted'), label: this.localized($r('app.string.app_new_session_105')) + ' · ' + project.name,
          onAction: () => this.onNewChatInProject(project) })
      }
    }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
  }

  @Builder private taskRow($$: NavigationRowBinding) {
    if ($$.row?.task) {
      Stack({ alignContent: Alignment.Start }) {
        if (this.taskSelected($$.row)) {
          Row() {
            Row().layoutWeight(1).height(this.taskCardHeight($$.row))
              .borderRadius(ComponentMetrics.controlRadius).backgroundColor($r('app.color.navigation_selected'))
          }.width('100%').padding({ left: this.taskCardInset($$.row) })
        }
        Row() {
          Button({ type: ButtonType.Normal, stateEffect: true }) {
            Row({ space: 10 }) {
              this.taskAvatar($$.row)
              Column({ space: 3 }) {
                // Time shares the title line so the context line keeps the full width.
                Row({ space: 8 }) {
                  Text(this.taskTitle($$.row.task)).fontSize(ComponentMetrics.typeBody)
                    .fontColor(this.windowChrome.enabled && !this.taskSelected($$.row) ? $r('app.color.text_secondary') : $r('app.color.text_primary'))
                    .fontWeight(this.taskSelected($$.row) ? FontWeight.Medium : FontWeight.Regular)
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                  if (this.taskTime($$.row.task)) Text(this.taskTime($$.row.task)).fontSize(ComponentMetrics.typeCaption)
                    .fontColor($r('app.color.text_muted')).maxLines(1).flexShrink(0)
                }.width('100%')
                // Sessions nested under their project already show host and project in the tree.
                if ($$.row.kind !== 'task') Text(this.taskContextLine($$.row)).fontSize(ComponentMetrics.typeCaption)
                  .fontColor($r('app.color.text_muted')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              if ($$.row.task.pinned && this.shortcut($$.row) !== 'pinned') WorkbenchIcon({ name: 'pin', iconSize: 12, strokeWidth: 1.4,
                color: $r('app.color.text_muted') })
              if (this.activity($$.row.task) !== 'idle' || $$.row.task.unreadReplyId) {
                SessionActivityBadge({ state: this.activity($$.row.task), unread: !!$$.row.task.unreadReplyId })
              }
            }.width('100%')
          }.id((this.shortcut($$.row) ? this.shortcut($$.row) + '-' : '') + 'task-session-' + $$.row.task.id).layoutWeight(1)
            .constraintSize({ minHeight: this.taskCardHeight($$.row) })
            .padding({ left: this.taskContentInset($$.row), right: 10, top: this.compactTask($$.row) ? 4 : 8, bottom: this.compactTask($$.row) ? 4 : 8 })
            .backgroundColor(Color.Transparent)
            .hoverEffect(HoverEffect.Highlight)
            .accessibilityText(this.taskTitle($$.row.task) + ', ' + this.taskContext($$.row) + ($$.row.task.pinned ? this.localized($r('app.string.chat_pinned_401')) : '') +
              ($$.row.task.id === this.selectedTaskId ? this.localized($r('app.string.chat_current_chat')) : '') + this.statusDescription($$.row.task) + this.localized($r('app.string.chat_swipe_left_to_archive_or_pin_long_press_for_actions')))
            .onClick(() => this.taskAction($$.id, 'select'))
            .bindContextMenu(this.taskContextMenu($$.id), ResponseType.LongPress)
        }.width('100%').constraintSize({ minHeight: this.taskCardHeight($$.row) })
        if (this.taskSelected($$.row)) {
          Row().width(3).height(20).borderRadius(2).backgroundColor(this.accent)
            .margin({ left: this.taskBarInset($$.row) }).accessibilityLevel('no')
        }
      }.width('100%')
    }
  }

  @Builder private taskActions($$: NavigationRowBinding) {
    if ($$.row?.task) {
      Row({ space: 2 }) {
        Button({ type: ButtonType.Normal, stateEffect: true }) {
          Column({ space: 2 }) {
            WorkbenchIcon({ name: $$.row.task.pinned ? 'unpin' : 'pin', iconSize: ComponentMetrics.iconInline, strokeWidth: 1.4,
              color: $r('app.color.text_secondary') })
            Text($$.row.task.pinned ? this.localized($r('app.string.chat_unpin_404')) : this.localized($r('app.string.chat_pin'))).fontSize(ComponentMetrics.typeCaption)
              .fontColor($r('app.color.text_secondary'))
          }
        }.id((this.shortcut($$.row) ? this.shortcut($$.row) + '-' : '') + 'session-swipe-pin-' + $$.row.task.id).width(60)
          .height(ComponentMetrics.touchSize).padding(0).borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor($r('app.color.component_highlight')).enabled(!this.actionBusy)
          .accessibilityText($$.row.task.pinned ? this.localized($r('app.string.chat_unpin_404')) : this.localized($r('app.string.chat_pin_chat'))).onClick(() => this.taskAction($$.id, 'pin'))
        Button({ type: ButtonType.Normal, stateEffect: true }) {
          Column({ space: 2 }) {
            WorkbenchIcon({ name: 'archive', iconSize: ComponentMetrics.iconInline, strokeWidth: 1.4,
              color: $r('app.color.text_secondary') })
            Text($r('app.string.chat_archive')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          }
        }.id((this.shortcut($$.row) ? this.shortcut($$.row) + '-' : '') + 'session-swipe-archive-' + $$.row.task.id).width(56)
          .height(ComponentMetrics.touchSize).padding(0).borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor($r('app.color.component_inset')).enabled(!this.actionBusy)
          .accessibilityText(this.localized($r('app.string.chat_archive_chat'))).onClick(() => this.taskAction($$.id, 'archive'))
      }.height(ComponentMetrics.touchSize).padding({ left: ComponentMetrics.spaceXs })
    }
  }

  // The swipe callback itself is not a builder call site. Create its live $$ binding here.
  @Builder private taskSwipeActions(id: string) {
    this.taskActions({ id, row: this.currentRow(id) })
  }

  // Long press lists every row action; swipe actions stay as shortcuts. All items route through
  // taskAction, which re-resolves the row and applies the busy guard.
  @Builder private taskMenu($$: NavigationRowBinding) {
    Menu() {
      if ($$.row?.task) {
        MenuItem({ content: $$.row.task.pinned ? this.localized($r('app.string.chat_unpin_404')) : this.localized($r('app.string.chat_pin')) })
          .id((this.shortcut($$.row) ? this.shortcut($$.row) + '-' : '') + 'session-menu-pin-' + $$.row.task.id)
          .constraintSize({ minHeight: ComponentMetrics.touchSize }).enabled(!this.actionBusy)
          .onClick(() => this.taskAction($$.id, 'pin'))
        MenuItem({ content: this.localized($r('app.string.chat_archive')) })
          .id((this.shortcut($$.row) ? this.shortcut($$.row) + '-' : '') + 'session-menu-archive-' + $$.row.task.id)
          .constraintSize({ minHeight: ComponentMetrics.touchSize }).enabled(!this.actionBusy)
          .onClick(() => this.taskAction($$.id, 'archive'))
        MenuItem({ content: this.localized($r('app.string.chat_manage_chat')) })
          .id((this.shortcut($$.row) ? this.shortcut($$.row) + '-' : '') + 'session-menu-manage-' + $$.row.task.id)
          .constraintSize({ minHeight: ComponentMetrics.touchSize })
          .onClick(() => this.taskAction($$.id, 'manage'))
      }
    }
  }

  // Like the swipe builder, the menu opens on a retained row and needs its own live binding.
  @Builder private taskContextMenu(id: string) {
    this.taskMenu({ id, row: this.currentRow(id) })
  }

  build() {
    List({ scroller: this.scroller, space: 0 }) {
      ForEach(this.rows, (row: ProjectNavigationRow) => {
        if ((row.kind === 'task' || row.kind === 'pinned-task' || row.kind === 'recent-task') && row.task) {
          ListItem() {
            this.taskRow({ id: row.id, row: this.currentRow(row.id) })
          }.width('100%').swipeAction({ end: () => { this.taskSwipeActions(row.id) }, edgeEffect: SwipeEdgeEffect.None })
        } else ListItem() {
          if (row.kind === 'recent') {
            if ((row.count ?? 0) > 0) this.sectionRow('recent', $r('app.string.chat_recent_chats'))
          }
          else if (row.kind === 'recent-empty') Row().height(0)
          else if (row.kind === 'pinned') {
            if ((row.count ?? 0) > 0) this.pinnedRow()
          }
          else if (row.kind === 'pinned-empty') Row().height(0)
          else if (row.kind === 'remote') this.sectionRow('remote', $r('app.string.chat_machines_and_projects'), row.unreadCount ?? 0)
          else if (row.kind === 'local-environments') Text($r('app.string.settings_local_development_environments'))
             .fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_muted'))
             .width('100%').padding({ left: ComponentMetrics.spaceMd, top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
           else if (row.kind === 'global') this.sectionRow('global', $r('app.string.chat_global_chat'), row.unreadCount ?? 0)
          else if (row.kind === 'separator') Row().height(ComponentMetrics.spaceSm)
          else if (row.kind === 'host' && row.group) this.hostRow(row.group.host, row.unreadCount ?? 0)
          else if (row.kind === 'project' && row.project && row.group) this.projectRow(row.project, row.group.host, row.unreadCount ?? 0)
          else Text(row.project ? this.localized($r('app.string.chat_no_chats_yet')) : this.localized($r('app.string.chat_no_projects_yet'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
            .width('100%').constraintSize({ minHeight: 32 }).textAlign(TextAlign.Start).padding({ left: row.project ? 45 : 22 })
        }.width('100%')
      }, (row: ProjectNavigationRow) => row.id)
    }.id('project-navigation-tree').width('100%').height('100%').padding({ left: 8, right: 8, top: 4, bottom: 8 })
      .scrollBar(BarState.Auto).scrollBarWidth(3).onAppear(() => this.revealSelection())
  }
}
