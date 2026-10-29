import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { localized } from '../../../shared/i18n/Localization';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';

/** Sidebar content only: persistence, navigation guards and terminal lifetime stay with the caller. */
@Component
export struct SessionManagementPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop globalSession: boolean = false;
  @Prop kind: string = 'task';
  @Prop name: string = '';
  @Prop projectName: string = '';
  @Prop hostName: string = '';
  @Prop directory: string = '';
  onInsertDirectory: () => void = (): void => {};
  @Prop archived: boolean = false;
  @Prop archiveCount: number = 0;
  @Prop restoreCount: number = 0;
  @Prop deleteCount: number = 0;
  @Prop deletionProgress: boolean = false;
  @Prop remoteDeleted: boolean = false;
  @Prop removedHost: boolean = false;
  @Prop lastRecords: boolean = false;
  @Prop busy: boolean = false;
  @Prop error: string = '';
  @Prop deleteConfirm: boolean = false;
  onName: (value: string) => void = (_value: string): void => {};
  onSave: () => void = (): void => {};
  onRegenerateTitle: () => void = (): void => {};
  onToggleArchive: () => void = (): void => {};
  onRestoreArchived: () => void = (): void => {};
  onEditProject: () => void = (): void => {};
  onRequestDelete: () => void = (): void => {};
  onCancelDelete: () => void = (): void => {};
  onDelete: () => void = (): void => {};
  onBack: () => void = (): void => {};

  private itemName(): string { return this.kind === 'project' ? this.localized($r('app.string.chat_project')) : this.localized($r('app.string.chat_chat')); }
  private confirming(): boolean { return this.deleteCount > 0 && this.deleteConfirm; }
  @Builder private action(id: string, title: string, icon: string, action: () => void) {
    Button({ type: ButtonType.Normal }) { ActionLabel({ label: title, icon }) }.id(id).height(44).width('100%').fontSize(13).borderRadius(8)
      .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
      .enabled(!this.busy).onClick(action)
  }
  @Builder private details() {
    Column({ space: 8 }) {
      Column({ space: 6 }) {
        Row() {
          Text(this.kind === 'project' ? this.localized($r('app.string.chat_project_name_label')) : this.localized($r('app.string.chat_chat_name_label'))).fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          if (this.archived) Text($r('app.string.chat_archived')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
        }.width('100%')
        TextInput({ text: this.name, placeholder: this.kind === 'project' ? this.localized($r('app.string.chat_project_name_placeholder')) : this.localized($r('app.string.chat_chat_name_placeholder')) }).id('management-name')
          .height(44).width('100%').fontSize(14).maxLength(80).borderRadius(8).padding({ left: 8, right: 8 })
          .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted'))
          .backgroundColor($r('app.color.raised_background')).enabled(!this.busy && !this.deletionProgress).onChange(this.onName)
      }.width('100%')
      Button(this.busy ? this.localized($r('app.string.chat_processing')) : this.localized($r('app.string.chat_save_name')), { type: ButtonType.Normal }).id('management-save-name')
        .height(44).width('100%').fontSize(13).borderRadius(8)
        .backgroundColor($r('app.color.text_primary')).fontColor($r('app.color.app_background'))
        .enabled(!this.busy && !this.deletionProgress && this.name.trim().length > 0).onClick(this.onSave)
      if (this.kind === 'task' && !this.archived) this.action('management-regenerate-title', this.localized($r('app.string.chat_regenerate_title')), 'refresh', this.onRegenerateTitle)
      if (this.error) Text(this.error).id('management-error').fontSize(12).lineHeight(18)
        .fontColor($r('app.color.error_color')).width('100%').wordBreak(WordBreak.BREAK_ALL)
      if (this.kind === 'project') this.action('management-edit-project', this.localized($r('app.string.chat_project_settings')), 'edit', this.onEditProject)
      if (this.globalSession) {
        Text($r('app.string.chat_global_chat_runs_on_phone')).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      } else if (this.kind === 'task' || this.directory.length > 0) {
        Divider().color($r('app.color.divider_color'))
        Column({ space: 5 }) {
          if (this.kind === 'task') Text(this.projectName).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
          Text(this.hostName).id('management-host').fontSize(13).fontColor($r('app.color.text_primary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
          Text(this.directory).id('management-directory').fontSize(12).lineHeight(18).fontFamily('monospace')
            .fontColor($r('app.color.text_secondary')).width('100%').wordBreak(WordBreak.BREAK_ALL).copyOption(CopyOptions.InApp)
          Text($r('app.string.chat_long_press_the_directory_to_copy')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).width('100%')
          if (this.kind === 'task') {
          Button({ type: ButtonType.Normal }) { ActionLabel({ label: this.localized($r('app.string.chat_insert_directory_into_draft')), icon: 'folder' }) }.id('management-insert-directory').height(44).width('100%')
            .fontSize(12).borderRadius(8).backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
            .enabled(!this.busy && !this.archived).onClick(this.onInsertDirectory)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      Divider().color($r('app.color.divider_color'))
      if (this.kind === 'project') {
        if (this.archiveCount > 0) this.action('management-toggle-archive', this.localized($r('app.string.chat_archive_chat_count'), this.archiveCount), 'archive', this.onToggleArchive)
        if (this.restoreCount > 0 && !this.removedHost) this.action('management-restore-archived', this.localized($r('app.string.chat_restore_chat_count'), this.restoreCount), 'refresh', this.onRestoreArchived)
        if (this.archiveCount === 0 && this.deleteCount === 0) Text($r('app.string.chat_no_started_chats_yet_drafts_are_preserved')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
      } else if (this.deletionProgress) {
        Text($r('app.string.chat_deletion_is_incomplete_continue_cleanup_to_finish')).fontSize(ComponentMetrics.typeCaption).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
      } else if (this.archived && this.removedHost) {
        Text($r('app.string.chat_the_ssh_connection_was_removed_only_local_records_can_be_cleaned_')).fontSize(ComponentMetrics.typeCaption).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
      } else {
        Text(this.archived ? this.localized($r('app.string.chat_restored_chats_reappear_in_the_list')) : this.localized($r('app.string.chat_archived_chats_move_to_the_archive_and_can_be_restored_at_any_tim')))
          .fontSize(ComponentMetrics.typeCaption).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
        this.action('management-toggle-archive', this.archived ? this.localized($r('app.string.chat_restore_chat')) : this.localized($r('app.string.chat_archive_chat')), this.archived ? 'refresh' : 'archive', this.onToggleArchive)
      }
      if (this.deleteCount > 0) {
        if (this.confirming()) this.confirmation()
        else {
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: this.kind === 'project' ? this.localized($r('app.string.chat_delete_archived_count'), this.deleteCount) : this.deletionProgress ? this.localized($r('app.string.chat_continue_cleanup')) :
              this.removedHost ? this.localized($r('app.string.chat_delete_local_archive')) : this.localized($r('app.string.chat_permanently_delete_chat')), icon: 'trash', color: $r('app.color.error_color') })
          }.id('management-request-delete')
            .height(44).width('100%').fontSize(13).borderRadius(8)
            .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.error_color'))
            .enabled(!this.busy).onClick(this.onRequestDelete)
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private confirmation() {
    Column({ space: 8 }) {
      Text((this.kind === 'project' ? this.localized($r('app.string.chat_delete_archived_count_title'), this.deleteCount) : this.deletionProgress ? this.localized($r('app.string.chat_continue_cleanup_468')) : this.localized($r('app.string.chat_permanently_delete'))) + '「' + this.name + '」').fontSize(13).lineHeight(19).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
      Text(this.remoteDeleted ? this.localized($r('app.string.chat_the_remote_pi_session_was_deleted_local_records_will_now_be_clean')) : this.globalSession ? this.localized($r('app.string.chat_delete_local_chat_history_and_agent_context_this_cannot_be_undone')) : this.removedHost ?
        this.localized($r('app.string.chat_the_connection_was_removed_only_local_records_will_be_cleaned_up_')) : this.localized($r('app.string.chat_delete_local_records_and_remote_pi_sessions_this_cannot_be_undone')))
        .fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary')).width('100%')
      if (this.kind === 'project') Text($r('app.string.chat_regular_chats_and_drafts_are_preserved_failed_deletions_can_be_re')).fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary')).width('100%')
      if (this.lastRecords) Text($r('app.string.chat_deleting_the_last_record_also_removes_the_project_entry_and_bindi')).fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary')).width('100%')
      Button(this.localized($r('app.string.chat_keep_history')), { type: ButtonType.Normal }).id('management-cancel-delete').height(44).width('100%').fontSize(13).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
        .enabled(!this.busy).onClick(this.onCancelDelete)
      Button(this.busy ? this.localized($r('app.string.chat_cleaning_up')) : this.deletionProgress ? this.localized($r('app.string.chat_continue_cleanup')) : this.localized($r('app.string.chat_confirm_deletion')), { type: ButtonType.Normal }).id('management-confirm-delete')
        .height(44).width('100%').fontSize(13).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.error_color'))
        .enabled(!this.busy).onClick(this.onDelete)
    }.id('management-delete-confirmation').width('100%').padding(8).alignItems(HorizontalAlign.Start)
      .border({ width: 1, color: $r('app.color.divider_color') }).borderRadius(8)
  }
  build() {
    Column() {
      Row() {
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
          .id('management-back').width(44).height(44).padding(0).backgroundColor(Color.Transparent).enabled(!this.busy)
          .accessibilityText(this.confirming() ? this.localized($r('app.string.chat_cancel_cleanup')) : this.localized($r('app.string.chat_back_to_projects_and_chats')))
          .onClick(() => { if (this.confirming()) this.onCancelDelete(); else this.onBack(); })
        Text(this.kind === 'project' ? this.localized($r('app.string.chat_manage_project')) : this.localized($r('app.string.chat_manage_chat'))).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.height(44).width('100%').border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
      Scroll() {
        Column() { this.details() }.width('100%').padding(8).alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto).scrollBarWidth(3)
    }.id('session-management-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
