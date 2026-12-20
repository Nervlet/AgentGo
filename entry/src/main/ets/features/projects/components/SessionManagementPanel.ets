import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { FrameUpdate } from '../../../shared/model/FrameUpdate';
import { localized } from '../../../shared/i18n/Localization';
import { LengthMetrics } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { IconButton } from '../../../shared/components/IconButton';
import { NavigationGuardBar } from '../../../shared/components/NavigationGuardBar';
import { StatusChip } from '../../../shared/components/StatusChip';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

// Rows share one icon column so labels and inset dividers line up across groups.
const ROW_ICON_BOX: number = 24;
const ROW_MIN_HEIGHT: number = 48;
const ROW_TEXT_INSET: number = ComponentMetrics.spaceMd + ROW_ICON_BOX + ComponentMetrics.spaceMd;

/** Body of the manage chat/project dialog: persistence, navigation guards and terminal lifetime stay with the caller. */
@Component
export struct SessionManagementPanel {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop globalSession: boolean = false;
  @Prop kind: string = 'task';
  @Prop renameOnly: boolean = false;
  @Prop name: string = '';
  @Prop savedName: string = '';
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
  @Prop leaveConfirm: boolean = false;
  @Prop maxHeight: number = 560;
  onName: (value: string) => void = (_value: string): void => {};
  onCancelRename: () => void = (): void => {};
  onSave: () => void = (): void => {};
  onRegenerateTitle: () => void = (): void => {};
  onToggleArchive: () => void = (): void => {};
  onRestoreArchived: () => void = (): void => {};
  onEditProject: () => void = (): void => {};
  onRequestDelete: () => void = (): void => {};
  onCancelDelete: () => void = (): void => {};
  onDelete: () => void = (): void => {};
  onKeepEditing: () => void = (): void => {};
  onDiscard: () => void = (): void => {};

  @State private copied: boolean = false;
  private copiedTimer: number = -1;
  private alive: boolean = true;
  private focusFrame: FrameUpdate = new FrameUpdate(true);

  private focusRename(): void {
    if (!this.renameOnly) return;
    this.focusFrame.request(this.getUIContext(), () => {
      try { this.getUIContext().getFocusController().requestFocus('management-name'); } catch (_) {}
    });
  }

  aboutToDisappear(): void {
    this.focusFrame.cancel();
    this.alive = false;
    if (this.copiedTimer !== -1) clearTimeout(this.copiedTimer);
  }

  private confirming(): boolean { return this.deleteCount > 0 && this.deleteConfirm; }
  private editable(): boolean { return !this.busy && !this.deletionProgress; }
  // Save appears only for an edited name; regenerated titles are saved by the caller.
  private renamed(): boolean { return this.name !== this.savedName && this.name.trim().length > 0; }
  private hasLocation(): boolean { return this.globalSession || this.kind === 'task' || this.directory.length > 0; }

  private revertName(): void {
    this.onName(this.savedName);
    try { this.getUIContext().getFocusController().clearFocus(); } catch (_) {}
  }

  private async copyDirectory(): Promise<void> {
    const directory = this.directory;
    if (!directory) return;
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, directory));
      if (!this.alive) return;
      this.copied = true;
      if (this.copiedTimer !== -1) clearTimeout(this.copiedTimer);
      this.copiedTimer = setTimeout((): void => { if (this.alive) { this.copied = false; this.copiedTimer = -1; } }, 1800);
    } catch (_) {
      if (!this.alive) return;
      try { this.getUIContext().getPromptAction().showToast({ message: this.localized($r('app.string.chat_could_not_copy_try_again')), duration: 2000 }); } catch (_) {}
    }
  }

  @Builder private rowIcon(icon: string, color: ResourceColor) {
    Row() { WorkbenchIcon({ name: icon, iconSize: ComponentMetrics.iconAction, color }) }
      .width(ROW_ICON_BOX).flexShrink(0).justifyContent(FlexAlign.Center).accessibilityLevel('no')
  }
  @Builder private rowDivider() {
    Divider().color($r('app.color.settings_divider')).strokeWidth(0.5).margin({ left: ROW_TEXT_INSET })
  }
  @Builder private actionRow(id: string, label: string, icon: string, action: () => void, destructive: boolean = false,
    available: boolean = true, chevron: boolean = false) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: ComponentMetrics.spaceMd }) {
        this.rowIcon(icon, destructive ? $r('app.color.error_color') : $r('app.color.text_secondary'))
        Text(label).fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody)
          .fontColor(destructive ? $r('app.color.error_color') : $r('app.color.text_primary'))
          .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (chevron) WorkbenchIcon({ name: 'chevron-right', iconSize: ComponentMetrics.iconInline, color: $r('app.color.text_muted') })
      }.width('100%')
    }.id(id).width('100%').constraintSize({ minHeight: ROW_MIN_HEIGHT })
      .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd, top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
      .borderRadius(0).backgroundColor(Color.Transparent).hoverEffect(HoverEffect.Highlight)
      .enabled(available).opacity(available ? 1 : 0.5).onClick(action)
  }
  @Builder private note(message: string) {
    Text(message).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
      .fontColor($r('app.color.text_secondary')).width('100%').padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd })
  }

  @Builder private nameField() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Row({ space: ComponentMetrics.spaceSm }) {
        Text(this.kind === 'project' ? this.localized($r('app.string.chat_project_name_label')) : this.localized($r('app.string.chat_chat_name_label')))
          .fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        if (this.archived) StatusChip({ label: this.localized($r('app.string.chat_archived')) })
      }.width('100%').padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceXs })
      Row() {
        // Generated titles are long and the sidebar is narrow, so the name wraps instead of scrolling.
        TextArea({ text: this.name, placeholder: this.kind === 'project' ? this.localized($r('app.string.chat_project_name_placeholder')) : this.localized($r('app.string.chat_chat_name_placeholder')) })
          .id('management-name').layoutWeight(1).constraintSize({ minHeight: ComponentMetrics.touchSize })
          .fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody).maxLength(80).onAppear(() => this.focusRename())
          .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceXs, top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
          .fontColor($r('app.color.text_primary')).placeholderColor($r('app.color.text_muted'))
          .backgroundColor(Color.Transparent).borderRadius(0).enterKeyType(EnterKeyType.Done)
          .enabled(this.editable()).onChange((value: string) => this.onName(value.replace(/[\r\n]+/g, ' ')))
          .onSubmit(() => { if (this.editable() && this.renamed()) this.onSave(); })
        if (!this.renameOnly && this.kind === 'task' && !this.archived) {
          IconButton({ buttonId: 'management-regenerate-title', icon: 'refresh', label: this.localized($r('app.string.chat_regenerate_title')),
            available: this.editable(), onAction: () => this.onRegenerateTitle() })
        }
      }.width('100%').constraintSize({ minHeight: ROW_MIN_HEIGHT }).padding({ right: ComponentMetrics.spaceXs })
        .borderRadius(ComponentMetrics.surfaceRadius).backgroundColor($r('app.color.raised_background'))
      if (this.renameOnly || this.renamed()) {
        Row({ space: ComponentMetrics.spaceSm }) {
          FormAction({ actionId: 'management-revert-name', label: this.localized($r('app.string.chat_cancel')), quiet: true,
            available: !this.busy, onAction: () => { if (this.renameOnly) this.onCancelRename(); else this.revertName(); } })
          FormAction({ actionId: 'management-save-name', label: this.localized($r('app.string.chat_save_name')), primary: true,
            busy: this.busy, available: this.editable() && this.renamed(), onAction: () => this.onSave() })
        }.width('100%').justifyContent(FlexAlign.End)
      }
    }.width('100%')
  }

  @Builder private location() {
    Column() {
      if (this.globalSession) {
        Row({ space: ComponentMetrics.spaceMd }) {
          this.rowIcon('phone', $r('app.color.text_secondary'))
          Text($r('app.string.chat_global_chat_runs_on_phone')).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
        }.width('100%').constraintSize({ minHeight: ROW_MIN_HEIGHT }).padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd })
      } else {
        Row({ space: ComponentMetrics.spaceMd }) {
          this.rowIcon('server', $r('app.color.text_secondary'))
          Text(this.hostName).id('management-host').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
            .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).wordBreak(WordBreak.BREAK_ALL)
        }.width('100%').constraintSize({ minHeight: ROW_MIN_HEIGHT }).padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd })
        this.rowDivider()
        Row({ space: ComponentMetrics.spaceMd }) {
          this.rowIcon('folder', $r('app.color.text_secondary'))
          Column({ space: 2 }) {
            if (this.kind === 'task' && this.projectName) Text(this.projectName).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
              .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            // The sidebar is narrow: keep the leaf of the path visible; the copy button copies all of it.
            if (this.directory) Text(this.directory).id('management-directory')
              .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
              .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).ellipsisMode(EllipsisMode.START)
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          if (this.directory) {
            IconButton({ buttonId: 'management-copy-directory', icon: this.copied ? 'check' : 'copy', iconSize: ComponentMetrics.iconInline,
              label: this.copied ? this.localized($r('app.string.chat_copied')) : this.localized($r('app.string.chat_copy_path')),
              onAction: () => { this.copyDirectory(); } })
          }
        }.width('100%').constraintSize({ minHeight: ROW_MIN_HEIGHT })
          .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceXs, top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
        if (this.kind === 'task') {
          this.rowDivider()
          this.actionRow('management-insert-directory', this.localized($r('app.string.chat_insert_directory_into_draft')), 'compose',
            this.onInsertDirectory, false, !this.busy && !this.archived)
        }
      }
    }.width('100%').borderRadius(ComponentMetrics.surfaceRadius).backgroundColor($r('app.color.raised_background')).clip(true)
  }

  // Archive and restore are reversible and apply immediately; project settings open the project editor.
  @Builder private actions() {
    Column() {
      if (this.kind === 'project') {
        this.actionRow('management-edit-project', this.localized($r('app.string.chat_project_settings')), 'settings', this.onEditProject, false, !this.busy, true)
        if (this.archiveCount > 0) {
          this.rowDivider()
          this.actionRow('management-toggle-archive', this.localized($r('app.string.chat_archive_chat_count'), this.archiveCount), 'archive', this.onToggleArchive, false, !this.busy)
        }
        if (this.restoreCount > 0 && !this.removedHost) {
          this.rowDivider()
          this.actionRow('management-restore-archived', this.localized($r('app.string.chat_restore_chat_count'), this.restoreCount), 'refresh', this.onRestoreArchived, false, !this.busy)
        }
      } else {
        this.actionRow('management-toggle-archive', this.archived ? this.localized($r('app.string.chat_restore_chat')) : this.localized($r('app.string.chat_archive_chat')),
          this.archived ? 'refresh' : 'archive', this.onToggleArchive, false, !this.busy)
      }
    }.width('100%').borderRadius(ComponentMetrics.surfaceRadius).backgroundColor($r('app.color.raised_background')).clip(true)
  }

  private deleteLabel(): string {
    if (this.kind === 'project') return this.localized($r('app.string.chat_delete_archived_count'), this.deleteCount);
    if (this.deletionProgress) return this.localized($r('app.string.chat_continue_cleanup'));
    return this.removedHost ? this.localized($r('app.string.chat_delete_local_archive')) : this.localized($r('app.string.chat_permanently_delete_chat'));
  }

  @Builder private confirmation() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Text((this.kind === 'project' ? this.localized($r('app.string.chat_delete_archived_count_title'), this.deleteCount) : this.deletionProgress ? this.localized($r('app.string.chat_continue_cleanup_468')) : this.localized($r('app.string.chat_permanently_delete'))) + '「' + this.name + '」').fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%').wordBreak(WordBreak.BREAK_ALL)
      Text(this.remoteDeleted ? this.localized($r('app.string.chat_the_remote_pi_session_was_deleted_local_records_will_now_be_clean')) : this.globalSession ? this.localized($r('app.string.chat_delete_local_chat_history_and_agent_context_this_cannot_be_undone')) : this.removedHost ?
        this.localized($r('app.string.chat_the_connection_was_removed_only_local_records_will_be_cleaned_up_')) : this.localized($r('app.string.chat_delete_local_records_and_remote_pi_sessions_this_cannot_be_undone')))
        .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
      if (this.kind === 'project') Text($r('app.string.chat_regular_chats_and_drafts_are_preserved_failed_deletions_can_be_re')).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
      if (this.lastRecords) Text($r('app.string.chat_deleting_the_last_record_also_removes_the_project_entry_and_bindi')).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
      Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap, justifyContent: FlexAlign.End,
        space: { main: LengthMetrics.vp(ComponentMetrics.spaceSm), cross: LengthMetrics.vp(ComponentMetrics.spaceSm) } }) {
        FormAction({ actionId: 'management-cancel-delete', label: this.localized($r('app.string.chat_keep_history')), available: !this.busy, onAction: this.onCancelDelete })
        FormAction({ actionId: 'management-confirm-delete', label: this.busy ? this.localized($r('app.string.chat_cleaning_up')) : this.deletionProgress ? this.localized($r('app.string.chat_continue_cleanup')) : this.localized($r('app.string.chat_confirm_deletion')),
          destructive: true, busy: this.busy, onAction: this.onDelete })
      }.width('100%').margin({ top: ComponentMetrics.spaceXs })
    }.id('management-delete-confirmation').width('100%').padding(ComponentMetrics.spaceMd).alignItems(HorizontalAlign.Start)
      .borderRadius(ComponentMetrics.surfaceRadius).backgroundColor($r('app.color.raised_background'))
      .border({ width: 1, color: $r('app.color.error_color'), radius: ComponentMetrics.surfaceRadius })
  }

  @Builder private details() {
    Column({ space: ComponentMetrics.spaceLg }) {
      if (this.error) FormFeedback({ message: this.error, error: true }).id('management-error')
      this.nameField()
      if (!this.renameOnly) {
        if (this.hasLocation()) this.location()
        if (this.deletionProgress) this.note(this.localized($r('app.string.chat_deletion_is_incomplete_continue_cleanup_to_finish')))
        else if (this.archived && this.removedHost) {
          this.note(this.localized($r('app.string.chat_the_ssh_connection_was_removed_only_local_records_can_be_cleaned_')))
        } else this.actions()
      }
      if (this.kind === 'project' && this.archiveCount === 0 && this.deleteCount === 0) this.note(this.localized($r('app.string.chat_no_started_chats_yet_drafts_are_preserved')))
      if (!this.renameOnly && this.deleteCount > 0) {
        if (this.confirming()) this.confirmation()
        else {
          Column() {
            this.actionRow('management-request-delete', this.deleteLabel(), 'trash', this.onRequestDelete, true, !this.busy)
          }.width('100%').borderRadius(ComponentMetrics.surfaceRadius).backgroundColor($r('app.color.raised_background')).clip(true)
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Column() {
      NavigationGuardBar({ visible: this.leaveConfirm, onContinue: () => this.onKeepEditing(), onDiscard: () => this.onDiscard() })
      Scroll() {
        Column() { this.details() }.width('100%')
          .padding({ left: ComponentMetrics.spaceLg, right: ComponentMetrics.spaceLg, top: ComponentMetrics.spaceLg, bottom: ComponentMetrics.spaceLg })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').constraintSize({ maxHeight: this.maxHeight }).align(Alignment.Top).scrollBar(BarState.Auto).scrollBarWidth(3)
        .edgeEffect(EdgeEffect.None)
    }.id('session-management').width('100%')
  }
}
