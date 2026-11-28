import { localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { LengthMetrics } from '@kit.ArkUI';
import { localized } from '../../../shared/i18n/Localization';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { ProjectProfile, TaskSession, taskDisplayTitle } from '../../../core/workspace/WorkbenchModels';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { IconButton } from '../../../shared/components/IconButton';
import { PageHeader } from '../../../shared/components/PageHeader';
import { ArchiveMachine, ArchiveLocation, archiveTree, archiveMatches, archiveUseSplit, archiveNavigationWidth, isArchivedSession, archiveLocationKey, reconcileArchiveSelection } from '../model/ArchiveTree';
@Component
export struct ArchivedSessionsPage {
  @StorageProp('appLanguageRevision') @Watch('onLanguageChanged') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  private taskTitle(task: TaskSession): string { this.appLanguageRevision; return taskDisplayTitle(task); }

  @Prop @Watch('reconcileSelection') tasks: TaskSession[] = [];
  @Prop @Watch('reconcileSelection') projects: ProjectProfile[] = [];
  @Prop @Watch('reconcileSelection') hosts: HostProfile[] = [];
  @Prop @Watch('reconcileSelection') availableWidth: number = 340;
  @Prop @Watch('reconcileSelection') busy: boolean = false;
  @Prop error: string = '';
  @Prop @Watch('back') backRequest: number = 0;
  @State private query: string = '';
  @State private selectedKey: string = '';
  @State private selectedName: string = '';
  @State private selectedHost: string = '';
  @State private selectedDirectory: string = '';
  @State private selectedProjectId: string = '';
  @State private collapsed: string[] = [];
  @State private confirming: boolean = false;
  private navigationScroller: Scroller = new Scroller();
  private sessionScroller: ListScroller = new ListScroller();
  onRestore: (id: string) => void = () => {};
  onRestoreMany: (ids: string[]) => Promise<void> = async () => {};
  onDelete: (id: string) => Promise<void> = async () => {};
  onDeleteMany: (ids: string[]) => Promise<void> = async () => {};
  onCleanRemovedHost: (id: string) => Promise<void> = async () => {};
  onClose: () => void = () => {};
  aboutToAppear(): void {
    this.reconcileSelection();
  }
  private onLanguageChanged(): void {
    if (this.selectedKey === 'global') {
      this.selectedName = this.localized($r('app.string.chat_global_chat'));
      this.selectedHost = this.localized($r('app.string.chat_this_phone'));
    } else this.reconcileSelection();
  }
  private reconcileSelection(): void {
    // Commit publishes optimistically; retain the open detail until the operation is durable or rolled back.
    if (this.busy) return;
    const machines = archiveTree(this.hosts, this.projects, this.tasks);
    const key = reconcileArchiveSelection(this.selectedKey, machines, this.globalTasks(), this.split());
    if (!key) { this.selectedKey = ''; this.selectedName = ''; this.selectedHost = ''; this.selectedDirectory = ''; this.selectedProjectId = ''; return; }
    if (key === 'global') { if (this.selectedKey !== key) this.selectGlobal(); return; }
    for (const machine of machines) {
      const location = machine.locations.find((item: ArchiveLocation) => item.key === key);
      if (!location) continue;
      if (this.selectedKey !== key) this.select(location, machine);
      else { this.selectedName = location.name; this.selectedHost = machine.name; this.selectedDirectory = location.directory; this.selectedProjectId = location.projectId; }
      return;
    }
  }
  private split(): boolean { return archiveUseSplit(this.availableWidth); }
  private back(): void {
    if (this.busy || this.confirming) return;
    if (!this.split() && this.selectedKey) this.selectedKey = '';
    else this.onClose();
  }
  private allArchived(): TaskSession[] { return this.tasks.filter((t: TaskSession) => isArchivedSession(t, this.projects)); }
  private globalTasks(): TaskSession[] { return this.tasks.filter((t: TaskSession) => t.scope === 'global' && t.archived); }
  private matching(location: ArchiveLocation, hostName: string): TaskSession[] {
    return location.tasks.filter((t: TaskSession) => archiveMatches(t, this.query, hostName + ' ' + location.name));
  }
  private visibleLocation(location: ArchiveLocation, host: string): boolean {
    return this.matching(location, host).length > 0;
  }
  private machines(): ArchiveMachine[] {
    this.appLanguageRevision;
    return archiveTree(this.hosts, this.projects, this.tasks).filter((m: ArchiveMachine) => m.locations.some((l: ArchiveLocation) => this.visibleLocation(l, m.name)));
  }
  private count(machine: ArchiveMachine): number { return machine.locations.reduce((n: number, l: ArchiveLocation) => n + this.matching(l, machine.name).length, 0); }
  private canRestore(task: TaskSession): boolean {
    return !task.deletion && (task.scope === 'global' || this.hosts.some((host: HostProfile) => host.id === task.hostId && !host.removed));
  }
  private restorableSessions(): TaskSession[] { return this.sessions().filter((task: TaskSession) => this.canRestore(task)); }
  private sessions(): TaskSession[] {
    return this.allArchived().filter((t: TaskSession) => (this.selectedKey === 'global' ? t.scope === 'global' :
      t.scope !== 'global' && archiveLocationKey(t.hostId, t.projectId, t.directory) === this.selectedKey) && archiveMatches(t, this.query, this.selectedHost + ' ' + this.selectedName));
  }
  private select(location: ArchiveLocation, machine: ArchiveMachine): void {
    this.selectedKey = location.key; this.selectedName = location.name; this.selectedHost = machine.name;
    this.selectedDirectory = location.directory; this.selectedProjectId = location.projectId;
    try { this.sessionScroller.scrollTo({xOffset: 0, yOffset: 0}); } catch (_) {};
  }
  private selectGlobal(): void {
    this.selectedKey = 'global'; this.selectedName = this.localized($r('app.string.chat_global_chat')); this.selectedHost = this.localized($r('app.string.chat_this_phone'));
    this.selectedDirectory = ''; this.selectedProjectId = ''; try { this.sessionScroller.scrollTo({xOffset: 0, yOffset: 0}); } catch (_) {};
  }
  private async requestDelete(task: TaskSession): Promise<void> {
    if (this.busy || this.confirming) return;
    this.confirming = true;
    try {
      const global = task.scope === 'global';
      const removed = !global && !this.hosts.some((host: HostProfile) => host.id === task.hostId && !host.removed);
      const result = await this.getUIContext().getPromptAction().showDialog({
        title: task.deletion ? this.localized($r('app.string.chat_continue_cleaning_up_this_chat')) : removed ? this.localized($r('app.string.chat_delete_local_archive_486')) : this.localized($r('app.string.chat_permanently_delete_this_chat')),
        message: '「' + this.taskTitle(task) + '」\n' + (global ? this.localized($r('app.string.chat_global_chat_this_phone')) : this.selectedHost + ' / ' + task.project) +
          '\n\n' + (task.deletion?.stage === 'local_pending' ? (task.deletion.hostname ? this.localized($r('app.string.chat_the_remote_pi_session_was_deleted_local_records_will_now_be_clean')) : this.localized($r('app.string.chat_continue_cleaning_up_local_records_this_cannot_be_undone'))) :
            global ? this.localized($r('app.string.chat_delete_chat_history_and_agent_context_on_this_phone_this_cannot_b')) : removed ?
            this.localized($r('app.string.chat_the_ssh_connection_was_removed_delete_local_chat_history_drafts_a')) :
            this.localized($r('app.string.chat_delete_both_local_records_and_remote_pi_sessions_this_cannot_be_u'))) + this.lastRecordWarning([task.id]),
        buttons: [{text: this.localized($r('app.string.chat_cancel')), color: $r('app.color.text_secondary')}, {text: task.deletion ? this.localized($r('app.string.chat_continue_cleanup')) : removed ? this.localized($r('app.string.chat_delete_local_records')) : this.localized($r('app.string.chat_delete_permanently')), color: $r('app.color.error_color')}]
      });
      if (result.index === 1) await this.onDelete(task.id);
    } catch (_) { /* Dismissal is cancellation; operation errors are displayed by the owner. */ }
    finally { this.confirming = false; }
  }
  private lastRecordWarning(ids: string[]): string {
    const projectId = this.tasks.find((task: TaskSession) => ids.includes(task.id))?.projectId;
    return projectId && !this.tasks.some((task: TaskSession) => task.projectId === projectId && !ids.includes(task.id)) ?
      this.localized($r('app.string.chat_nthese_are_the_project_s_last_records_the_project_entry_and_bindi')) : '';
  }
  private async requestDeleteMany(): Promise<void> {
    if (this.busy || this.confirming) return;
    const tasks = this.sessions(); if (!tasks.length) return;
    const ids = tasks.map((task: TaskSession) => task.id);
    this.confirming = true;
    try {
      const global = tasks[0].scope === 'global'; const removed = !global && !this.hosts.some((host: HostProfile) => host.id === tasks[0].hostId && !host.removed);
      const result = await this.getUIContext().getPromptAction().showDialog({ title: this.localized($r('app.string.chat_delete_archive_count_question'), ids.length),
        message: '「' + this.selectedName + '」\n' + (global ? this.localized($r('app.string.chat_delete_local_chat_history_and_agent_context')) : removed ?
          this.localized($r('app.string.chat_the_connection_was_removed_only_local_records_will_be_deleted_rem')) : this.localized($r('app.string.chat_delete_local_records_and_corresponding_remote_pi_sessions_project'))) +
          this.localized($r('app.string.chat_nthis_cannot_be_undone_regular_chats_and_drafts_are_preserved_fai')) + this.lastRecordWarning(ids),
        buttons: [{ text: this.localized($r('app.string.chat_cancel')), color: $r('app.color.text_secondary') }, { text: this.localized($r('app.string.chat_confirm_deletion')), color: $r('app.color.error_color') }] });
      if (result.index === 1) await this.onDeleteMany(ids);
    } catch (_) {} finally { this.confirming = false; }
  }
  private async requestCleanRemovedHost(machine: ArchiveMachine): Promise<void> {
    if (!machine.removed || this.busy || this.confirming) return;
    this.confirming = true;
    try {
      const count = this.tasks.filter((task: TaskSession) => task.scope !== 'global' && task.hostId === machine.id).length;
      const result = await this.getUIContext().getPromptAction().showDialog({
        title: this.localized($r('app.string.chat_clean_up_local_records_for_this_removed_connection')),
        message: this.localized($r('app.string.chat_clean_host_records'), machine.name, count),
        buttons: [{text: this.localized($r('app.string.chat_cancel')), color: $r('app.color.text_secondary')}, {text: this.localized($r('app.string.chat_clean_up_local_records')), color: $r('app.color.error_color')}]
      });
      if (result.index === 1) {
        await this.onCleanRemovedHost(machine.id);
        if (!this.error && machine.locations.some((location: ArchiveLocation) => location.key === this.selectedKey)) {
          this.selectedKey = '';
          const next = this.machines()[0];
          if (this.split() && next?.locations.length) this.select(next.locations[0], next);
        }
      }
    } catch (_) { /* Dialog dismissal leaves all records untouched. */ }
    finally { this.confirming = false; }
  }
  @Builder private deleteAction(id: string, label: string, action: () => void) {
    IconButton({ buttonId: id, icon: 'trash', label, color: $r('app.color.text_muted'),
      available: !this.busy && !this.confirming, onAction: action })
  }
  @Builder private navigation() {
    Scroll(this.navigationScroller) {
      Column({space: 4}) {
        Text($r('app.string.chat_remote_hosts')).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_muted')).width('100%').padding({left: 12, top: 8, bottom: 6})
        ForEach(this.machines(), (machine: ArchiveMachine) => {
          Row() {
          Button({type: ButtonType.Normal, stateEffect: false}) {
            Row({space: 8}) {
              WorkbenchIcon({name: 'server', iconSize: 15, strokeWidth: 1.4})
              Text(machine.name + (machine.removed ? this.localized($r('app.string.chat_removed_507')) : '')).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_secondary')).layoutWeight(1).maxLines(1).textOverflow({overflow: TextOverflow.Ellipsis})
              Text(this.count(machine).toString()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
              WorkbenchIcon({name: !this.query && this.collapsed.includes(machine.id) ? 'chevron-right' : 'chevron-down', iconSize: 13})
            }.width('100%')
          }.id('archive-machine-' + machine.id).constraintSize({minHeight: ComponentMetrics.touchSize}).layoutWeight(1).padding({left: 12, right: 12})
            .backgroundColor(Color.Transparent).onClick(() => {this.collapsed = this.collapsed.includes(machine.id) ? this.collapsed.filter((id: string) => id !== machine.id) : this.collapsed.concat([machine.id]);})
          if (machine.removed) this.deleteAction('archive-clean-host-' + machine.id,
            this.localized($r('app.string.chat_clean_host_named'), machine.name), () => { this.requestCleanRemovedHost(machine); })
          }.width('100%')
          if (this.query || !this.collapsed.includes(machine.id)) {
            ForEach(machine.locations.filter((l: ArchiveLocation) => this.visibleLocation(l, machine.name)), (location: ArchiveLocation) => {
              Button({type: ButtonType.Normal, stateEffect: false}) {
                Row({space: 8}) {
                  WorkbenchIcon({name: 'folder', iconSize: 15, strokeWidth: 1.4})
                  Column({space: 3}) {
                    Text(location.name).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).width('100%').maxLines(1).textOverflow({overflow: TextOverflow.Ellipsis})
                    if (machine.locations.filter((l: ArchiveLocation) => l.projectId === location.projectId).length > 1)
                      Text(location.directory).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).width('100%').maxLines(1).textOverflow({overflow: TextOverflow.Ellipsis})
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  Text(this.matching(location, machine.name).length.toString()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
                }.width('100%')
              }.id('archive-location-' + location.projectId + '-' + location.hostId).width('100%').constraintSize({minHeight: ComponentMetrics.touchSize}).padding({left: 28, right: 12, top: 8, bottom: 8}).borderRadius(ComponentMetrics.controlRadius)
                .backgroundColor(this.selectedKey === location.key ? $r('app.color.component_highlight') : Color.Transparent)
                .onClick(() => this.select(location, machine))
            }, (location: ArchiveLocation) => location.key)
          }
        }, (machine: ArchiveMachine) => JSON.stringify([machine.id, machine.name, machine.removed,
          machine.locations.map((location: ArchiveLocation) => [location.key, location.name,
            location.tasks.map((task: TaskSession) => task.id)])]))
        if (!this.machines().length && !this.globalTasks().filter((t: TaskSession) => archiveMatches(t, this.query, this.localized($r('app.string.chat_global_chat_this_phone_510')))).length)
          Text(this.query ? this.localized($r('app.string.chat_no_matching_archived_chats')) : this.localized($r('app.string.chat_no_archived_chats_yet'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).padding({left:12, top:10, bottom:14}).width('100%')
        if (this.globalTasks().filter((t: TaskSession) => archiveMatches(t, this.query, this.localized($r('app.string.chat_global_chat_this_phone_510')))).length > 0) {
        Divider().strokeWidth(0.5).color($r('app.color.subtle_border')).margin({top:12, bottom:8})
        Button({type: ButtonType.Normal, stateEffect: false}) {
          Row() {
            Text($r('app.string.chat_global_chat')).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
            Text(this.globalTasks().filter((t: TaskSession) => archiveMatches(t, this.query, this.localized($r('app.string.chat_global_chat_this_phone_510')))).length.toString()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
            WorkbenchIcon({name:'chevron-right', iconSize:13})
          }.width('100%')
        }.id('archive-global').width('100%').constraintSize({minHeight: ComponentMetrics.touchSize}).padding({left:12,right:12}).borderRadius(ComponentMetrics.controlRadius)
          .backgroundColor(this.selectedKey === 'global' ? $r('app.color.component_highlight') : Color.Transparent).onClick(() => this.selectGlobal())
        }
      }.width('100%').padding({left:8,right:8,bottom:20}).alignItems(HorizontalAlign.Start)
    }.width('100%').height('100%').align(Alignment.TopStart).scrollBar(BarState.Auto)
  }
  @Builder private sessionRow(task: TaskSession) {
    Row({space: 4}) {
      Column({space: 6}) {
        Text(this.taskTitle(task) || this.localized($r('app.string.chat_untitled_chat'))).fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%').maxLines(2).textOverflow({overflow: TextOverflow.Ellipsis})
        Text(task.deletion ? (task.deletion.stage === 'local_pending' && task.deletion.hostname ? this.localized($r('app.string.chat_remote_session_deleted_local_records_await_cleanup')) : this.localized($r('app.string.chat_deletion_incomplete_continue_cleanup'))) :
          task.messages.length ? task.messages[task.messages.length - 1].text.replace(/\s+/g,' ').slice(0,150) : this.localized($r('app.string.chat_no_messages_yet')))
          .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).width('100%').maxLines(1).textOverflow({overflow: TextOverflow.Ellipsis})
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (task.deletion) {
        FormAction({ actionId: 'archive-continue-' + task.id, label: this.localized($r('app.string.chat_continue_cleanup')), destructive: true,
          available: !this.busy && !this.confirming, onAction: () => { this.requestDelete(task); } })
      } else {
      if (this.canRestore(task)) FormAction({ actionId: 'archive-restore-' + task.id, label: this.localized($r('app.string.chat_restore_517')),
        available: !this.busy && !this.confirming, onAction: () => this.onRestore(task.id) })
      this.deleteAction('archive-delete-' + task.id, this.localized($r('app.string.chat_delete_chat_named'), this.taskTitle(task)), () => {this.requestDelete(task);})
      }
    }.id('archived-session-' + task.id).width('100%').padding({top:12,bottom:12,left:4,right:0})
  }
  @Builder private content() {
    Column() {
      if (!this.selectedKey) {
        Column({space:12}) {
          WorkbenchIcon({name:'archive',iconSize:30,strokeWidth:1.3,color:$r('app.color.text_muted')})
          Text(this.allArchived().length ? this.localized($r('app.string.chat_choose_archive_location')) : this.localized($r('app.string.chat_no_archived_chats_yet'))).fontSize(ComponentMetrics.typeLabel).fontColor($r('app.color.text_secondary'))
          if (this.allArchived().length) Text($r('app.string.chat_browse_by_host_and_project_or_view_global_chats')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        Column({space:6}) {
          Text(this.selectedName).fontSize(ComponentMetrics.typeHeading).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%').maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis})
          Text(this.localized($r('app.string.chat_archive_location_count'), this.selectedHost, this.sessions().length)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).width('100%')
          if (this.selectedDirectory) Text(this.selectedDirectory).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
            .width('100%').maxLines(2).textOverflow({overflow:TextOverflow.Ellipsis}).copyOption(CopyOptions.LocalDevice)
            .attributeModifier(localSelectionCopy)
          if (this.sessions().length > 1) {
            Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap,
              space: { main: LengthMetrics.vp(ComponentMetrics.spaceSm), cross: LengthMetrics.vp(ComponentMetrics.spaceSm) } }) {
              if (this.restorableSessions().length) FormAction({ actionId: 'archive-restore-many',
                label: this.localized($r('app.string.chat_restore_chat_count'), this.restorableSessions().length), available: !this.busy,
                onAction: () => { this.onRestoreMany(this.restorableSessions().map((task: TaskSession) => task.id)); } })
              FormAction({ actionId: 'archive-delete-many', label: this.localized($r('app.string.chat_delete_chat_count'), this.sessions().length),
                destructive: true, available: !this.busy && !this.confirming, onAction: () => { this.requestDeleteMany(); } })
            }.width('100%').padding({top:6})
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({top:18,bottom:14})
        Divider().strokeWidth(0.5).color($r('app.color.subtle_border'))
        List({scroller:this.sessionScroller}) {
          ForEach(this.sessions(), (task: TaskSession) => {ListItem(){this.sessionRow(task)}}, (task: TaskSession) => JSON.stringify([task.id, task.title, task.deletion]))
          if (!this.sessions().length) ListItem() {
            Text(this.query ? this.localized($r('app.string.chat_no_matching_chats_in_this_location')) : this.localized($r('app.string.chat_no_archived_chats_in_this_location'))).id('archive-empty').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_muted')).padding({top:32,bottom:32}).width('100%')
          }
        }.id('archive-session-list').width('100%').layoutWeight(1).divider({strokeWidth:0.5,color:$r('app.color.subtle_border')}).scrollBar(BarState.Auto)
      }
    }.width('100%').height('100%').padding({left:16,right:16})
  }
  @Builder private archivedCount() {
    Text(this.allArchived().length.toString()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
  }
  build() {
    Column() {
      PageHeader({ title: this.localized($r('app.string.chat_archived_chats_483')), level: 2, backVisible: true,
        backAccessibilityLabel: !this.split() && this.selectedKey ? this.localized($r('app.string.chat_back_to_archive_locations')) : this.localized($r('app.string.chat_back_to_chats')),
        actionEnabled: !this.busy && !this.confirming, onBack: () => this.back(), accessory: (): void => { this.archivedCount(); } })
      Row({space:8}) {
        WorkbenchIcon({name:'search',iconSize:16,strokeWidth:1.4})
        TextInput({text:this.query,placeholder:this.localized($r('app.string.chat_search_chats_hosts_or_projects'))}).id('archive-search').layoutWeight(1)
          .constraintSize({minHeight: ComponentMetrics.touchSize}).padding(0).fontSize(ComponentMetrics.typeBody)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted')).onChange((v:string) => this.query=v)
      }.width('100%').padding({left:16,right:16}).backgroundColor($r('app.color.component_inset'))
      if (this.error) Row() { FormFeedback({ message: this.error, error: true }) }.id('archive-error').width('100%').padding(12)
      if (this.busy) Text($r('app.string.chat_processing_please_wait')).width('100%').padding({left:16,top:8,bottom:8}).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
      Row() {
        Column(){this.navigation()}.id('archive-navigation').width(this.split()?archiveNavigationWidth(this.availableWidth):(this.selectedKey?0:this.availableWidth)).height('100%')
          .visibility(this.split() || !this.selectedKey ? Visibility.Visible : Visibility.Hidden)
          .backgroundColor($r('app.color.sidebar_background')).border({width:{right:this.split()?0.5:0},color:$r('app.color.subtle_border')})
        Column(){this.content()}.id('archive-content').width(this.split()?this.availableWidth-archiveNavigationWidth(this.availableWidth):(this.selectedKey?this.availableWidth:0)).height('100%')
          .visibility(this.split() || this.selectedKey.length > 0 ? Visibility.Visible : Visibility.Hidden)
      }.width('100%').layoutWeight(1)
    }.id('archived-sessions-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
