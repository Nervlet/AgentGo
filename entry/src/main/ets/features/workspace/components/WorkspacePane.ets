import { WindowHeader } from '../../../shared/components/WindowHeader';
import { AppKeyboardFocus } from '../../../shared/model/AppKeyboard';
import { localized } from '../../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { AgentTurnChanges } from '../../../core/agent/AgentProtocol';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { CredentialRuntime } from '../../../core/credentials/CredentialRuntime';
import { SshConnectionPane } from '../../connections/components/SshConnectionPane';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { WorkspaceRuntime, WorkspaceHandle } from '../service/WorkspaceRuntime';
import { WorkspaceView, emptyWorkspaceView } from '../service/WorkspaceController';
import { RemoteEntry, GitChange, GitCommit, DiffLine, DiffScope, diffScopeLabel, displayPath, fileLanguage, lineDiff, parentPath } from '../model/WorkspaceModels';
import { RemoteCodeView } from './RemoteCodeView';
import { WorkspaceImagePreview } from './WorkspaceImagePreview';
import { WorkspaceDocumentPreview } from './WorkspaceDocumentPreview';
import { IMAGE_PREVIEW_BYTES, imagePreviewMime, markdownPreview } from '../../../core/files/FilePreview';
import { RemoteDiffPreview } from './RemoteDiffPreview';
import { RemoteReadState } from './RemoteReadState';
import { GitHistoryList } from './GitHistoryList';
import { gitHistoryListWidth } from '../model/GitHistoryPresentation';
import { WorkspaceBreadcrumbs } from './WorkspaceBreadcrumbs';
import { ChatTextSelection } from '../../chat/service/ChatTextSelection';
import { DownloadView, emptyDownloadView, downloadSize } from '../service/RemoteFileDownload';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { LocalFilesRuntime } from '../../../core/files/LocalFilesRuntime';
import { localChild } from '../../../core/files/LocalWorkspaceModels';
import { FormAction } from '../../../shared/components/FormAction';
import { IconButton } from '../../../shared/components/IconButton';
import { FormFeedback } from '../../../shared/components/FormFeedback';

@Component
export struct WorkspacePane {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop @Watch('syncTurnContext') taskId: string = '';
  onReadChanges: (taskId: string, turnId?: string, path?: string) => Promise<AgentTurnChanges> = async () => { throw new Error(this.localized($r('app.string.workspace_connect_to_a_session_first'))); };
  @Prop @Watch('attach') workspaceId: string = '';
  @Prop @Watch('attach') directory: string = '';
  @Prop @Watch('attach') host: HostProfile | undefined = undefined;
  @Prop @Watch('activate') kind: string = 'tree';
  @Prop @Watch('activate') visible: boolean = true;
  onQuote: (id: string, text: string, side: boolean) => void = () => {};
  @Prop topReserved: number = 0;
  @StorageProp('workbenchForeground') @Watch('foregroundChanged') private foreground: boolean = true;
  onManageCredentials: () => void = (): void => {};
  @State private view: WorkspaceView = emptyWorkspaceView();
  @State private connection: SshConnectionState = { phase: 'idle', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  @State private credentials: CredentialInfo[] = [];
  @State private editConnection: SshConnectionState = { phase: 'idle', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0, requiresInteraction: false };
  @State private widthValue: number = 320;
  @State private query: string = '';
  @State private hidden: boolean = false;
  @State private attachError: string = '';
  @State private downloadState: DownloadView = emptyDownloadView();
  @State private localAction: string = '';
  @State private localName: string = '';
  @State private localError: string = '';
  @State private localBusy: boolean = false;
  @State private compareOpen: boolean = false;
  @State private compareLines: DiffLine[] = [];
  private handle?: WorkspaceHandle;
  private detachView?: () => void;
  private detachConnection?: () => void;
  private detachDownload?: () => void;
  private detachEditor?: () => void;
  private attachedKey: string = '';
  private fileScroller: Scroller = new Scroller();
  private changesScroller: Scroller = new Scroller();
  aboutToAppear(): void { this.attach(); }
  private keyboardOwner: number = AppKeyboardFocus.nextOwner();
  aboutToDisappear(): void {
    AppKeyboardFocus.release(this.keyboardOwner);
    this.detachView?.(); this.detachConnection?.(); this.detachDownload?.(); this.detachEditor?.(); this.attachedKey = '';
  }
  private attach(): void {
    const key = WorkspaceRuntime.hostKey(this.host) + '\0' + this.workspaceId + '\0' + this.directory;
    if (this.attachedKey === key) { this.activate(); return; }
    this.detachView?.(); this.detachConnection?.(); this.detachDownload?.(); this.detachEditor?.(); this.handle = undefined; this.attachedKey = key;
    this.query = ''; this.attachError = ''; this.localAction = ''; this.localName = ''; this.localError = ''; this.view = emptyWorkspaceView(); this.downloadState = emptyDownloadView();
    try {
      const handle = WorkspaceRuntime.open(this.getUIContext().getHostContext() as common.UIAbilityContext, this.host, this.workspaceId, this.directory);
      this.handle = handle;
      this.syncTurnContext();
      this.detachView = handle.controller.subscribe((view: WorkspaceView) => { this.view = view; });
      this.detachConnection = handle.connection.subscribe((state: SshConnectionState) => {
        this.connection = state;
        if (state.requiresInteraction) this.loadCredentials();
      });
      this.detachDownload = handle.download?.subscribe((view: DownloadView): void => {
        this.downloadState = view;
        if (view.busy && view.connection.requiresInteraction) this.loadCredentials();
      });
      this.detachEditor = handle.editor.subscribe((state: SshConnectionState): void => {
        this.editConnection = state; if (state.requiresInteraction) this.loadCredentials();
      });
      this.activate();
    } catch (error) { this.attachError = (error as Error).message; }
  }
  private async loadCredentials(): Promise<void> { try { this.credentials = await CredentialRuntime.vault().list(); } catch (_) { this.credentials = []; } }
  private syncTurnContext(): void {
    const taskId = this.taskId;
    if (!taskId) return;
    this.handle?.controller.setTurnContext(taskId, (turnId?: string, path?: string): Promise<AgentTurnChanges> => this.onReadChanges(taskId, turnId, path));
    if (this.visible && this.kind === 'diff') this.handle?.controller.activate('diff');
  }
  private activate(): void {
    if (!this.visible || !this.foreground || this.kind !== 'tree') AppKeyboardFocus.release(this.keyboardOwner);
    ChatTextSelection.dismiss();
    if (this.visible && this.foreground) {
      if (this.editConnection.requiresInteraction || this.connection.requiresInteraction || this.downloadState.busy && this.downloadState.connection.requiresInteraction) this.loadCredentials();
      this.handle?.controller.activate(this.kind);
    }
  }
  private foregroundChanged(): void {
    if (!this.foreground) AppKeyboardFocus.release(this.keyboardOwner);
    if (this.foreground && this.visible) this.handle?.controller.refresh(this.kind);
  }
  private refresh(): void { ChatTextSelection.dismiss(); this.handle?.controller.refresh(this.kind); }
  private async readDocumentImage(scope: string, path: string, limit: number): Promise<Uint8Array | undefined> {
    const handle = this.handle;
    if (!handle || scope !== this.attachedKey || !this.visible || !this.foreground) return undefined;
    const bytes = await handle.service.documentImage(path, limit);
    return scope === this.attachedKey ? bytes : undefined;
  }
  private openDocumentFile(scope: string, path: string, anchor: string): void {
    if (scope === this.attachedKey && this.visible && this.foreground) this.handle?.controller.openFile(path, true, anchor);
  }
  private navigateDirectory(path: string): void {
    ChatTextSelection.dismiss(); this.query = '';
    if (path === this.view.path && this.view.filePath) { this.handle?.controller.closeFile(); return; }
    this.fileScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    this.handle?.controller.list(path);
  }
  private wide(): boolean { return this.widthValue >= 620; }
  private listWidth(detail: boolean): number { return this.wide() ? Math.max(190, Math.min(260, this.widthValue * 0.34)) : detail ? 0 : this.widthValue; }
  private detailWidth(detail: boolean): number { return this.wide() ? this.widthValue - this.listWidth(detail) : detail ? this.widthValue : 0; }
  private filteredEntries(): RemoteEntry[] {
    return this.view.entries.filter((entry: RemoteEntry) => (this.hidden || !entry.name.startsWith('.')) && entry.name.toLowerCase().includes(this.query.toLowerCase()));
  }
  private changeLabel(change: GitChange): string {
    const notes: string[] = [];
    if (change.status === 'U') notes.push(this.localized($r('app.string.workspace_conflict')));
    if (change.scope === 'untracked') notes.push(this.localized($r('app.string.workspace_untracked')));
    if (change.previousPath) notes.push(this.localized($r('app.string.workspace_previous_path'), displayPath(change.previousPath)));
    if (change.binary) notes.push(this.localized($r('app.string.workspace_binary')));
    else if (change.added !== undefined && change.removed !== undefined) notes.push('+' + change.added + ' −' + change.removed);
    return notes.join(' · ');
  }
  private time(timestamp: number): string { return new Date(timestamp * 1000).toLocaleString(); }
  @Builder private icon(name: string, label: string, id: string, action: () => void) {
    IconButton({ icon: name, label: label, buttonId: id, onAction: action })
  }
  @Builder private note(message: string) {
    Text(message).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      .padding(ComponentMetrics.spaceMd).width('100%')
  }
  @Builder private changesHeader() {
    Column() {
      WindowHeader() {
        Row({ space: ComponentMetrics.spaceXs }) {
          if (this.view.change) this.icon('chevron-left', this.localized($r('app.string.workspace_back_to_files')), 'remote-back', () => this.handle?.controller.closeChange())
          Select([{ value: this.localized($r('app.string.workspace_current_turn')) }, { value: this.localized($r('app.string.workspace_all_uncommitted')) }, { value: this.localized($r('app.string.workspace_unstaged')) }, { value: this.localized($r('app.string.workspace_staged')) }])
            .id('diff-scope-selector').selected(['current_turn', 'uncommitted', 'unstaged', 'staged'].indexOf(this.view.diffScope))
            .value(diffScopeLabel(this.view.diffScope)).font({ size: ComponentMetrics.typeCaption }).fontColor($r('app.color.text_primary'))
            .backgroundColor(Color.Transparent).constraintSize({ minHeight: ComponentMetrics.touchSize }).layoutWeight(1).accessibilityText($r('app.string.workspace_diff_scope'))
            .onSelect((index: number) => {
              const scopes: DiffScope[] = ['current_turn', 'uncommitted', 'unstaged', 'staged'];
              this.handle?.controller.selectDiffScope(scopes[index]);
            })
          if (this.view.changesLoading) LoadingProgress().width(18).height(18)
          else if (this.widthValue - this.topReserved >= 320) {
            Text(this.localized($r('app.string.workspace_file_count'), this.view.changes.length)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).maxLines(1)
          }
          this.icon('refresh', this.localized($r('app.string.workspace_refresh_diff')), 'remote-refresh', () => this.refresh())
        }.id('remote-changes-header').width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding({ right: this.topReserved })
      }
      if (this.view.change && !this.wide()) {
        Text(displayPath(this.view.change.path)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary')).maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          .padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd, bottom: ComponentMetrics.spaceSm })
      }
    }.width('100%')
      .border({ width: { bottom: 0.5 }, color: $r('app.color.divider_color') })
  }
  private async localFileAction(action: string): Promise<void> {
    if (this.localBusy) return;
    if (action === 'export' && this.handle?.controller.hasFileEdits()) { this.localError = this.localized($r('app.string.workspace_save_or_discard_the_draft_before_exporting_the')); return; }
    this.localBusy = true; this.localError = '';
    try {
      const store = LocalFilesRuntime.store();
      const directory = this.directory + (this.view.path ? '/' + this.view.path : '');
      if (action === 'import') await store.importFiles(directory);
      else if (action === 'export') await store.exportFile(this.directory + '/' + this.view.filePath);
      else {
        const path = localChild(directory, this.localName);
        if (action === 'directory') await store.mkdir(path); else await store.write(path, '', 'missing');
        this.localAction = ''; this.localName = '';
      }
      await this.handle?.controller.list();
    } catch (error) { this.localError = (error as Error).message; }
    finally { this.localBusy = false; }
  }
  @Builder private localActions() {
    Column({ space: ComponentMetrics.spaceXs }) {
      Row() {
        FormAction({ label: this.localized($r('app.string.workspace_import')), actionId: 'workspace-import', available: !this.localBusy,
          onAction: (): void => { this.localFileAction('import'); } })
        this.icon('compose', this.localized($r('app.string.workspace_new_file')), 'workspace-new-file', (): void => { this.localAction = 'file'; this.localError = ''; })
        this.icon('folder-plus', this.localized($r('app.string.workspace_new_folder')), 'workspace-new-directory', (): void => { this.localAction = 'directory'; this.localError = ''; })
      }.width('100%')
      if (this.localAction) {
        Text(this.localAction === 'directory' ? this.localized($r('app.string.workspace_folder_name')) : this.localized($r('app.string.workspace_file_name'))).fontSize(ComponentMetrics.typeCaption).width('100%')
          .fontColor($r('app.color.text_primary'))
        TextInput({ text: this.localName }).id('workspace-new-name').height(ComponentMetrics.touchSize).fontSize(ComponentMetrics.typeBody)
          .onChange((value: string): void => { this.localName = value; })
        Row({ space: ComponentMetrics.spaceSm }) {
          FormAction({ label: this.localized($r('app.string.workspace_create')), primary: true, actionId: 'workspace-create', available: !this.localBusy,
            onAction: (): void => { this.localFileAction(this.localAction); } })
          FormAction({ label: this.localized($r('app.string.workspace_cancel')), available: !this.localBusy, onAction: (): void => { this.localAction = ''; this.localName = ''; } })
        }
      }
      if (this.localError) FormFeedback({ message: this.localError, error: true }).id('workspace-local-error')
    }.padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm }).width('100%')
  }
  @Builder private fileList() {
    Column() {
      if (!this.host) this.localActions()
      Row({ space: ComponentMetrics.spaceXs }) {
        TextInput({ text: this.query, placeholder: this.localized($r('app.string.workspace_filter_this_folder')) }).height(36).fontSize(ComponentMetrics.typeCaption).layoutWeight(1)
          .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).borderRadius(ComponentMetrics.chipRadius)
          .onChange((value: string) => { this.query = value; })
        FormAction({ actionId: 'remote-hidden-toggle', label: this.hidden ? this.localized($r('app.string.workspace_all')) : this.localized($r('app.string.workspace_regular')),
          accessibilityLabel: this.hidden ? this.localized($r('app.string.workspace_hide_dotfiles')) : this.localized($r('app.string.workspace_show_hidden_files')),
          onAction: (): void => { this.hidden = !this.hidden; } })
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
        .padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceXs, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
      List({ scroller: this.fileScroller, space: 0 }) {
        if (this.view.directoryError || this.view.entries.length === 0) {
          ListItem() { RemoteReadState({ loading: this.view.directoryLoading, error: this.view.directoryError, empty: this.localized($r('app.string.workspace_this_folder_is_empty')),
            onRetry: () => this.handle?.controller.list() }) }
        }
          ForEach(this.filteredEntries(), (entry: RemoteEntry) => {
            ListItem() {
              Button({ type: ButtonType.Normal }) {
                Row({ space: ComponentMetrics.spaceSm }) {
                  WorkbenchIcon({ name: entry.kind === 'directory' ? 'folder' : entry.kind === 'link' ? 'link' : 'file', iconSize: 17 })
                  Text(displayPath(entry.name)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary')).layoutWeight(1)
                    .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (entry.kind === 'directory') WorkbenchIcon({ name: 'chevron-right', iconSize: 13 })
                }.width('100%')
              }.id('remote-entry-' + entry.path).width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding({ left: 10, right: 8, top: 4, bottom: 4 })
                .borderRadius(0).backgroundColor(this.view.filePath === entry.path ? $r('app.color.selected_background') : Color.Transparent)
                .accessibilityText(this.localized($r('app.string.workspace_entry_accessibility'), entry.kind === 'directory' ? this.localized($r('app.string.workspace_folder_2')) : this.localized($r('app.string.workspace_files_2')), entry.name))
                .onClick(() => {
                  ChatTextSelection.dismiss();
                  if (entry.kind === 'directory') this.navigateDirectory(entry.path);
                  else this.handle?.controller.openFile(entry.path);
                })
            }
          }, (entry: RemoteEntry) => entry.path + ':' + entry.kind)
          if (this.filteredEntries().length === 0 && this.view.entries.length > 0) ListItem() { this.note(this.localized($r('app.string.workspace_no_files_match_this_filter'))) }
          if (this.view.directoryMore) {
            ListItem() {
              Row() {
                FormAction({ actionId: 'remote-directory-more', quiet: true,
                  label: this.view.entries.length >= 10000 ? this.localized($r('app.string.workspace_too_many_entries_open_a_subfolder_to_continue')) : this.localized($r('app.string.workspace_load_more_files')),
                  available: !this.view.directoryLoading && this.view.entries.length < 10000,
                  onAction: (): void => { this.handle?.controller.list(this.view.path, true); } })
              }.width('100%').justifyContent(FlexAlign.Center).padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceMd })
            }
          }
      }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).scrollBarWidth(2).edgeEffect(EdgeEffect.None)
    }.width('100%').height('100%')
  }
  private startDownload(): void {
    if (!this.foreground || this.downloadState.busy || !this.view.rootPath || !this.view.filePath) return;
    ChatTextSelection.dismiss();
    if (!this.host) { this.localFileAction('export'); return; }
    this.handle?.download?.start(this.view.rootPath, this.view.filePath);
  }
  @Builder private downloadStatus() {
    if (this.downloadState.phase !== 'idle') {
      Row({ space: ComponentMetrics.spaceSm }) {
        Column({ space: ComponentMetrics.spaceXs }) {
          Text(displayPath(this.downloadState.name)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          Text(this.downloadState.message).fontSize(ComponentMetrics.typeCaption)
            .fontColor(this.downloadState.phase === 'error' ? $r('app.color.error_color') : $r('app.color.text_secondary')).width('100%')
          if (this.downloadState.busy) {
            Text(downloadSize(this.downloadState.transferred) + ' / ' + downloadSize(this.downloadState.total))
              .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
          }
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (this.host && this.downloadState.busy && this.downloadState.phase === 'receiving') {
          FormAction({ actionId: 'remote-download-cancel', label: this.localized($r('app.string.workspace_cancel')),
            accessibilityLabel: this.localized($r('app.string.workspace_cancel_file_download')), onAction: (): void => { this.handle?.download?.cancel(); } })
        } else if (!this.downloadState.busy) {
          this.icon('close', this.localized($r('app.string.workspace_dismiss_download_notification')), 'remote-download-dismiss', () => this.handle?.download?.clear())
        }
      }.width('100%').padding(ComponentMetrics.spaceSm)
        .border({ width: { bottom: 0.5 }, color: $r('app.color.divider_color') })
    }
  }
  private showSaveLimits(): void {
    this.getUIContext().showAlertDialog({
      title: this.localized($r('app.string.workspace_save_limitations')),
      message: this.localized($r('app.string.workspace_save_limits_message')),
      primaryButton: { value: this.localized($r('app.string.workspace_got_it')), action: (): void => {} }
    });
  }
  private requestSave(): void {
    const edit = this.view.edit;
    if (!this.foreground || edit.loading || edit.saving || edit.blocked || edit.conflict || !edit.revision || edit.text === edit.original) return;
    if (edit.standardSaveAccepted) { this.handle?.controller.saveEditing(); return; }
    this.getUIContext().showAlertDialog({
      title: this.localized($r('app.string.workspace_save_as_a_regular_file')),
      message: this.localized($r('app.string.workspace_standard_save_message')),
      primaryButton: { value: this.localized($r('app.string.workspace_confirm_and_save')), action: (): void => { this.handle?.controller.confirmStandardSave(edit.identity); this.handle?.controller.saveEditing(); } },
      secondaryButton: { value: this.localized($r('app.string.workspace_cancel')), action: (): void => {} }
    });
  }
  private openCompare(): void {
    const edit = this.view.edit;
    if (!edit.conflict) return;
    this.compareLines = lineDiff(edit.remoteText, edit.text);
    this.compareOpen = true;
  }
  @Builder private compareSheet() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Row({ space: ComponentMetrics.spaceSm }) {
        Text($r('app.string.workspace_file_draft')).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
        this.icon('close', this.localized($r('app.string.workspace_close_comparison')), 'remote-compare-close', () => { this.compareOpen = false; })
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      RemoteDiffPreview({ lines: this.compareLines, identity: 'remote-editor-compare' }).layoutWeight(1)
    }.width('100%').height('100%').padding(ComponentMetrics.spaceSm)
  }
  @Builder private editorMenu() {
    Menu() {
      MenuItem({ content: this.localized($r('app.string.workspace_verify_file')) }).enabled(this.foreground && !this.view.edit.loading && !this.view.edit.saving && !this.view.edit.blocked)
        .id('remote-editor-check').onClick(() => this.handle?.controller.checkEditedFile())
      MenuItem({ content: this.localized($r('app.string.workspace_reload_file')) }).enabled(this.foreground && !this.view.edit.saving)
        .id('remote-editor-reload').onClick(() => this.handle?.controller.reloadEditor())
      MenuItem({ content: this.localized($r('app.string.workspace_view_save_limitations')) }).enabled(!this.view.edit.saving)
        .id('remote-editor-limits-menu').onClick(() => this.showSaveLimits())
    }
  }
  @Builder private textEditor() {
    Column({ space: ComponentMetrics.spaceXs }) {
      if (this.view.edit.loading || this.view.edit.saving) {
        Row({ space: ComponentMetrics.spaceSm }) {
          LoadingProgress().width(ComponentMetrics.iconInline).height(ComponentMetrics.iconInline)
          Text(this.view.edit.loading ? this.localized($r('app.string.workspace_reading_the_full_text')) : this.localized($r('app.string.workspace_saving_or_verifying_file'))).fontSize(ComponentMetrics.typeCaption)
            .fontColor($r('app.color.text_secondary'))
        }.width('100%')
      }
      if (this.view.edit.error) {
        FormFeedback({ message: this.view.edit.error, error: true })
      } else if (this.view.edit.message) {
        Text(this.view.edit.message).fontSize(ComponentMetrics.typeCaption)
          .fontColor(this.view.edit.text === this.view.edit.original ? $r('app.color.success_color') : $r('app.color.text_secondary')).width('100%')
      }
      if (this.view.edit.discardPending) {
        Column({ space: ComponentMetrics.spaceXs }) {
          Text($r('app.string.workspace_this_file_has_unsaved_changes_discarded_changes_cannot')).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).width('100%')
          Flex({ wrap: FlexWrap.Wrap }) {
            FormAction({ actionId: 'remote-editor-keep', label: this.localized($r('app.string.workspace_keep_editing')),
              onAction: (): void => { this.handle?.controller.keepEditing(); } }).margin({ right: ComponentMetrics.spaceSm, top: ComponentMetrics.spaceXs })
            FormAction({ actionId: 'remote-editor-discard', label: this.localized($r('app.string.workspace_discard_and_continue')), destructive: true,
              onAction: (): void => { this.handle?.controller.discardAndContinue(); } }).margin({ top: ComponentMetrics.spaceXs })
          }.width('100%')
        }.width('100%').padding({ top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
      }
      if (this.view.edit.conflict) {
        Column({ space: ComponentMetrics.spaceXs }) {
          Text($r('app.string.workspace_the_file_has_changed_your_draft_is_preserved')).fontSize(ComponentMetrics.typeBody)
            .fontColor($r('app.color.error_color')).width('100%')
          Flex({ wrap: FlexWrap.Wrap }) {
            FormAction({ actionId: 'remote-editor-overwrite', label: this.localized($r('app.string.workspace_overwrite_file')), destructive: true,
              available: !this.view.edit.saving, onAction: (): void => { this.handle?.controller.overwriteRemote(); } })
              .margin({ right: ComponentMetrics.spaceSm, top: ComponentMetrics.spaceXs })
            FormAction({ actionId: 'remote-editor-compare', label: this.localized($r('app.string.workspace_compare')),
              available: !this.view.edit.saving, onAction: (): void => this.openCompare() })
              .margin({ right: ComponentMetrics.spaceSm, top: ComponentMetrics.spaceXs })
            FormAction({ actionId: 'remote-editor-discard-conflict', label: this.localized($r('app.string.workspace_discard_draft')),
              available: !this.view.edit.saving, onAction: (): void => { this.handle?.controller.discardConflict(); } })
              .margin({ top: ComponentMetrics.spaceXs })
          }.width('100%')
        }.width('100%').padding({ top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
      } else if (this.host && !this.view.edit.standardSaveAccepted && !this.view.edit.blocked && !!this.view.edit.revision) {
        Row({ space: ComponentMetrics.spaceSm }) {
          Text($r('app.string.workspace_save_as_a_regular_file_2')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          FormAction({ actionId: 'remote-editor-limits', label: this.localized($r('app.string.workspace_view_limitations')), quiet: true,
            accessibilityLabel: this.localized($r('app.string.workspace_view_save_limitation_details')), onAction: (): void => this.showSaveLimits() })
        }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      }
      ForEach([this.view.edit.identity], (identity: number) => {
        TextArea({ text: this.view.edit.text, placeholder: this.localized($r('app.string.workspace_file_content')) }).id('remote-file-editor').width('100%').layoutWeight(1)
          .fontFamily('monospace').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary'))
          .backgroundColor($r('app.color.app_background')).borderRadius(ComponentMetrics.controlRadius)
          .padding(ComponentMetrics.spaceSm).maxLength(this.host ? 65536 : 262144).copyOption(CopyOptions.LocalDevice)
          .enabled(!this.view.edit.loading && !!this.view.edit.revision).accessibilityText($r('app.string.workspace_edit_file_content'))
          .onFocus((): void => AppKeyboardFocus.claim(this.keyboardOwner, 'editor'))
          .onBlur((): void => AppKeyboardFocus.release(this.keyboardOwner))
          .onDisAppear((): void => AppKeyboardFocus.release(this.keyboardOwner))
          .onChange((text: string) => this.handle?.controller.updateFileDraft(text, identity))
      }, (identity: number) => String(identity))
      Text((this.view.edit.text !== this.view.edit.original ? this.localized($r('app.string.workspace_unsaved')) : '') + this.localized($r('app.string.workspace_drafts_are_kept_only_for_this_app_session')))
        .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
    }.width('100%').height('100%').padding(ComponentMetrics.spaceSm)
      .bindSheet(this.compareOpen, this.compareSheet, { height: SheetSize.LARGE, showClose: false, dragBar: true,
        enableOutsideInteractive: false, onWillDismiss: (action: DismissSheetAction) => { this.compareOpen = false; action.dismiss(); } })
  }
  @Builder private filePreview() {
    Column() {
      if (this.view.filePath) {
        Row({ space: ComponentMetrics.spaceSm }) {
          Text(this.view.edit.open ? this.localized($r('app.string.workspace_file_content_utf_8')) : this.wide() ? displayPath((this.view.rootPath === '/' ? '' : this.view.rootPath) + '/' + this.view.filePath) : this.localized($r('app.string.workspace_full_file')))
            .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (this.view.edit.open) {
            FormAction({ actionId: 'remote-editor-finish', label: this.localized($r('app.string.workspace_done')), available: !this.view.edit.saving,
              onAction: (): void => { this.handle?.controller.finishEditing(); } })
            FormAction({ label: this.localized($r('app.string.workspace_save')), primary: true, actionId: 'remote-editor-save',
              available: this.foreground && !this.view.edit.loading && !this.view.edit.saving && !!this.view.edit.revision && !this.view.edit.blocked && !this.view.edit.conflict && this.view.edit.text !== this.view.edit.original,
              onAction: () => { this.requestSave(); } })
            // Menu anchor: IconButton has no bindMenu, so this keeps the same 44 vp icon-button metrics.
            Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'more', iconSize: ComponentMetrics.iconAction }) }
              .width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).padding(0).flexShrink(0)
              .borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent)
              .accessibilityText($r('app.string.workspace_more_file_editing_actions')).bindMenu(this.editorMenu)
          } else {
            if (this.view.file && !this.view.file.binary &&
              (markdownPreview(this.view.filePath) || imagePreviewMime(this.view.filePath) === 'image/svg+xml')) {
              FormAction({ actionId: 'workspace-preview-toggle', quiet: true,
                label: this.localized(this.view.fileSource ? $r('app.string.workspace_show_preview') : $r('app.string.workspace_show_source')),
                onAction: (): void => { this.handle?.controller.toggleFileSource(); } })
            }
            FormAction({ actionId: 'remote-edit-file', label: this.localized($r('app.string.workspace_edit')),
              available: this.foreground && !this.view.fileLoading && !!this.view.file && !this.view.file.binary && (this.host ? !this.view.file.truncated : this.view.file.size <= 262144),
              onAction: (): void => { this.handle?.controller.beginEditing(); } })
            FormAction({ actionId: 'remote-download-file', label: this.host ? this.localized($r('app.string.workspace_download')) : this.localized($r('app.string.workspace_export')),
              icon: 'download', quiet: true, available: this.foreground && !this.downloadState.busy && !!this.view.rootPath,
              accessibilityLabel: this.host ? this.localized($r('app.string.workspace_download_the_full_file_to_phone')) : this.localized($r('app.string.workspace_export_the_full_file')),
              onAction: (): void => this.startDownload() })
          }
          if (this.wide()) this.icon('close', this.localized($r('app.string.workspace_close_file_preview')), 'remote-close-file', () => this.handle?.controller.closeFile())
        }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding({ left: ComponentMetrics.spaceSm })
        if (!this.host && this.localError && !this.wide()) {
          Row() { FormFeedback({ message: this.localError, error: true }) }.width('100%').padding(ComponentMetrics.spaceMd)
        }
        if (this.view.edit.open) { Column() { this.textEditor() }.layoutWeight(1).width('100%') }
        else if (this.view.fileLoading || this.view.fileError) RemoteReadState({ loading: this.view.fileLoading, error: this.view.fileError,
          onRetry: () => this.handle?.controller.reloadFile() })
        else if (this.view.file) {
          if (this.view.edit.error) {
            Row() { FormFeedback({ message: this.view.edit.error, error: true }) }.width('100%').padding(ComponentMetrics.spaceMd)
          }
          if (this.view.file.imageSource && !this.view.fileSource) {
            WorkspaceImagePreview({ source: this.view.file.imageSource, name: this.view.filePath,
              onRetry: (): void => { this.handle?.controller.reloadFile(); } }).layoutWeight(1)
          } else if (imagePreviewMime(this.view.filePath) && this.view.file.size > IMAGE_PREVIEW_BYTES && !this.view.fileSource) {
            this.note(this.localized($r('app.string.workspace_image_preview_limit'), IMAGE_PREVIEW_BYTES / 1024 / 1024))
          } else if (this.view.file.binary) this.note(this.localized($r('app.string.workspace_binary_file_size'), this.view.file.size))
          else if (this.view.file.text.length === 0) this.note(this.localized($r('app.string.workspace_empty_file')))
          else {
            if (this.view.file.truncated) this.note(this.localized($r('app.string.workspace_large_file_previewing_only_the_first_64_kib')))
            if (markdownPreview(this.view.filePath) && !this.view.fileSource) {
              WorkspaceDocumentPreview({ source: this.view.file.text, path: this.view.filePath, scope: this.attachedKey, anchor: this.view.fileAnchor,
                onImage: (scope: string, path: string, limit: number) => this.readDocumentImage(scope, path, limit),
                onOpenFile: (scope: string, path: string, anchor: string) => this.openDocumentFile(scope, path, anchor)
              }).layoutWeight(1)
            } else {
              RemoteCodeView({ text: this.view.file.text, language: fileLanguage(this.view.filePath), identity: this.view.filePath }).layoutWeight(1)
            }
          }
        }
      } else this.note(this.localized($r('app.string.workspace_select_a_file_to_view_its_content')))
    }.width('100%').height('100%')
  }
  @Builder private files() {
    Column() {
      WindowHeader({ separatorWidth: 0.5 }) {
        Row() {
          if (this.view.path || this.view.filePath && !this.wide()) {
            this.icon('chevron-left', this.view.filePath && !this.wide() ? this.localized($r('app.string.workspace_back_to_files')) : this.localized($r('app.string.workspace_parent_folder')), 'remote-back', () => {
              this.query = '';
              if (this.wide()) this.navigateDirectory(parentPath(this.view.path));
              else this.handle?.controller.up();
            })
          }
          WorkspaceBreadcrumbs({ directory: this.view.rootPath || (this.directory.startsWith('/') ? this.directory : this.localized($r('app.string.workspace_working_directory'))), path: this.view.path,
            filePath: !this.wide() ? this.view.filePath : '',
            onNavigate: (path: string) => this.navigateDirectory(path) }).layoutWeight(1)
          if (this.view.directoryLoading) LoadingProgress().width(18).height(18).margin({ right: ComponentMetrics.spaceXs })
          this.icon('refresh', this.localized($r('app.string.workspace_refresh_current_tool')), 'remote-refresh', () => this.refresh())
        }.id('remote-file-path-bar').width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding({ right: this.topReserved })
      }
      Row() {
        Column() { this.fileList() }.width(this.listWidth(!!this.view.filePath)).height('100%')
          .visibility(this.wide() || !this.view.filePath ? Visibility.Visible : Visibility.None).clip(true)
        Column() { this.filePreview() }.width(this.detailWidth(!!this.view.filePath)).height('100%')
          .visibility(this.wide() || !!this.view.filePath ? Visibility.Visible : Visibility.None)
          .border({ width: { left: this.wide() ? 0.5 : 0 }, color: $r('app.color.divider_color') }).clip(true)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
  @Builder private changeRow(change: GitChange, selected: boolean, open: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: ComponentMetrics.spaceSm }) {
        Text(change.status).fontSize(ComponentMetrics.typeCaption).fontFamily('monospace').width(16)
          .fontColor(change.status === 'D' || change.status === 'U' ? $r('app.color.error_color') : $r('app.color.syntax_string'))
        Column({ space: 2 }) {
          Text(displayPath(change.path)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary')).width('100%').maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.changeLabel(change)) Text(this.changeLabel(change)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).width('100%').maxLines(1)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
    }.id('remote-change-' + change.id).width('100%').constraintSize({ minHeight: 48 }).padding({ left: 10, right: 8, top: 6, bottom: 6 })
      .borderRadius(0).backgroundColor(selected ? $r('app.color.selected_background') : Color.Transparent).onClick(open)
  }
  @Builder private changes() {
    Column() {
      this.changesHeader()
      Row() {
        Column() {
          List({ scroller: this.changesScroller }) {
            if (this.view.repository) ListItem() {
              Text(this.localized($r('app.string.workspace_repository_path'), displayPath(this.view.repository))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
                .maxLines(2).padding({ left: 10, right: 8, top: 6, bottom: 6 }).width('100%')
            }
            if (this.view.changesError || this.view.changes.length === 0) {
              ListItem() { RemoteReadState({ loading: this.view.changesLoading, error: this.view.changesError, empty: this.localized($r('app.string.workspace_no_changes_in_this_scope')),
                onRetry: () => this.handle?.controller.status() }) }
            }
              ForEach(this.view.changes, (change: GitChange) => {
                ListItem() { this.changeRow(change, change.id === this.view.change?.id, () => this.handle?.controller.openChange(change)) }
              }, (change: GitChange) => change.id + ':' + change.status + ':' + change.previousPath)
          }.width('100%').height('100%').scrollBar(BarState.Auto).scrollBarWidth(2)
        }.width(this.listWidth(!!this.view.change)).height('100%').visibility(this.wide() || !this.view.change ? Visibility.Visible : Visibility.None).clip(true)
        Column() {
          if (this.view.change) {
            if (this.wide()) this.note(displayPath(this.view.change.path) + (this.changeLabel(this.view.change) ? ' · ' + this.changeLabel(this.view.change) : ''))
            RemoteDiffPreview({ lines: this.view.diff, loading: this.view.diffLoading, error: this.view.diffError,
              identity: this.taskId + ':' + this.view.change.id,
              path: this.view.change.path, onQuote: (text: string, side: boolean) => this.onQuote(this.taskId, text, side),
              empty: this.view.change.status ? this.localized($r('app.string.workspace_no_text_diff_to_display')) : this.localized($r('app.string.workspace_this_file_has_no_changes_in_the_selected')),
              onRetry: () => { if (this.view.changesError) this.handle?.controller.status(); else if (this.view.change) this.handle?.controller.openChange(this.view.change); } }).layoutWeight(1)
          } else this.note(this.localized($r('app.string.workspace_select_a_changed_file_to_view_its_diff')))
        }.width(this.detailWidth(!!this.view.change)).height('100%').visibility(this.wide() || !!this.view.change ? Visibility.Visible : Visibility.None)
          .border({ width: { left: this.wide() ? 0.5 : 0 }, color: $r('app.color.divider_color') }).clip(true)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
  @Builder private historyList() {
    GitHistoryList({ graph: this.view.graph, selectedHash: this.view.commit?.hash ?? '', ref: this.view.ref, refs: this.view.refs,
      loading: this.view.historyLoading, error: this.view.historyError, more: this.view.historyMore,
      availableWidth: gitHistoryListWidth(this.widthValue), onSelect: (commit: GitCommit) => this.handle?.controller.openCommit(commit),
      onFilter: (ref: string) => this.handle?.controller.history(false, ref), onMore: () => this.handle?.controller.history(true),
      onRetry: () => this.handle?.controller.retryHistory() })
  }
  @Builder private commitDetail() {
    Column() {
      if (!this.view.commit) this.note(this.localized($r('app.string.workspace_select_a_commit_to_view_details_and_file')))
      else if (this.view.commitChange) {
        Row() {
          Text(displayPath(this.view.commitChange.path)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).maxLines(1).layoutWeight(1)
        }.constraintSize({ minHeight: 36 }).width('100%').padding({ left: 10, right: 10, top: ComponentMetrics.spaceXs, bottom: ComponentMetrics.spaceXs })
        RemoteDiffPreview({ lines: this.view.commitDiff, loading: this.view.commitDiffLoading, error: this.view.commitDiffError,
          identity: this.taskId + ':' + this.view.commit.hash + this.view.commitChange.id,
          path: this.view.commitChange.path, onQuote: (text: string, side: boolean) => this.onQuote(this.taskId, text, side),
          onRetry: () => { if (this.view.commitChange) this.handle?.controller.openCommitDiff(this.view.commitChange); } }).layoutWeight(1)
      } else {
        List() {
          ListItem() {
            Column({ space: ComponentMetrics.spaceXs }) {
              Text(this.view.commit.subject).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).width('100%')
              Text(this.view.commit.author + ' · ' + this.time(this.view.commit.timestamp)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
              Text(this.view.commit.hash).fontSize(ComponentMetrics.typeCaption).fontFamily('monospace').fontColor($r('app.color.text_muted')).width('100%').wordBreak(WordBreak.BREAK_ALL)
              if (this.view.commit.refs) Text(this.view.commit.refs).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.syntax_property')).width('100%')
              if (this.view.commit.parents.length > 1) Text($r('app.string.workspace_merge_commit_changes_relative_to_the_first_parent')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).width('100%')
            }.padding(10).width('100%')
          }
          if (this.view.commitLoading || this.view.commitError || this.view.commitFiles.length === 0) {
            ListItem() { RemoteReadState({ loading: this.view.commitLoading, error: this.view.commitError, empty: this.localized($r('app.string.workspace_this_commit_has_no_file_changes')),
              onRetry: () => { if (this.view.commit) this.handle?.controller.openCommit(this.view.commit); } }) }
          }
          ForEach(this.view.commitFiles, (change: GitChange) => {
            ListItem() { this.changeRow(change, false, () => this.handle?.controller.openCommitDiff(change)) }
          }, (change: GitChange) => change.id)
        }.width('100%').layoutWeight(1).scrollBar(BarState.Auto).scrollBarWidth(2)
      }
    }.width('100%').height('100%')
  }
  @Builder private history() {
    Column() {
      WindowHeader({ separatorWidth: 0.5 }) {
        Row() {
          if (this.view.commit) this.icon('chevron-left', this.view.commitChange ? this.localized($r('app.string.workspace_back_to_commit_details')) : this.localized($r('app.string.workspace_back_to_commit_history')), 'remote-back', () => {
            if (this.view.commitChange) this.handle?.controller.closeCommitDiff();
            else this.handle?.controller.closeCommit();
          })
          Text(this.view.commit && !this.wide() ? this.view.commitChange ? this.localized($r('app.string.workspace_file_changes')) : this.localized($r('app.string.workspace_commit_details')) : this.localized($r('app.string.workspace_commit_history')))
            .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_primary')).layoutWeight(1).padding({ left: this.view.commit ? 0 : 10 })
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.view.historyLoading) LoadingProgress().width(18).height(18).margin({ right: ComponentMetrics.spaceXs })
          this.icon('refresh', this.localized($r('app.string.workspace_refresh_commit_history')), 'remote-refresh', () => this.refresh())
        }.id('remote-history-header').width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding({ right: this.topReserved })
      }
      Stack({ alignContent: Alignment.TopStart }) {
        Column() { this.historyList() }.width(gitHistoryListWidth(this.widthValue)).height('100%')
          .visibility(this.wide() || !this.view.commit ? Visibility.Visible : Visibility.Hidden).clip(true)
        Column() { this.commitDetail() }.width(this.wide() ? this.widthValue - gitHistoryListWidth(this.widthValue) : this.widthValue).height('100%')
          .position({ x: this.wide() ? gitHistoryListWidth(this.widthValue) : 0, y: 0 })
          .visibility(this.wide() || !!this.view.commit ? Visibility.Visible : Visibility.Hidden)
          .border({ width: { left: this.wide() ? 0.5 : 0 }, color: $r('app.color.divider_color') }).clip(true)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }
  build() {
    Stack() {
      if (this.attachError) this.note(this.attachError)
      else if (this.host && this.editConnection.requiresInteraction) {
        SshConnectionPane({ host: this.host, state: this.editConnection, credentials: this.credentials,
          selectedCredentialId: this.editConnection.credentialId || '', credentialBusy: this.editConnection.credentialBusy || false,
          authActionLabel: this.localized($r('app.string.workspace_authenticate_and_edit_file')), onConnect: () => {}, onCancel: () => this.handle?.editor.cancel(),
          onTrust: () => { this.handle?.editor.trust?.(); },
          onAuthenticate: (kind: string, secret: string, passphrase: string) => this.handle?.editor.authenticate?.(kind, secret, passphrase),
          onSelectCredential: (credential: CredentialInfo) => this.handle?.editor.selectCredential?.(credential.id, credential.kind),
          onUseSaved: () => { this.handle?.editor.useSaved?.(); }, onManageCredentials: this.onManageCredentials })
      }
      else if (this.host && this.downloadState.busy && this.downloadState.phase === 'receiving' && this.downloadState.connection.requiresInteraction) {
        SshConnectionPane({ host: this.host, state: this.downloadState.connection, credentials: this.credentials,
          selectedCredentialId: this.downloadState.connection.credentialId || '', credentialBusy: this.downloadState.connection.credentialBusy || false,
          authActionLabel: this.localized($r('app.string.workspace_authenticate_and_download_file')), onConnect: () => {}, onCancel: () => this.handle?.download?.cancel(),
          onTrust: () => { this.handle?.download?.trust(); },
          onAuthenticate: (kind: string, secret: string, passphrase: string) => this.handle?.download?.authenticate(kind, secret, passphrase),
          onSelectCredential: (credential: CredentialInfo) => this.handle?.download?.selectCredential(credential.id, credential.kind),
          onUseSaved: () => { this.handle?.download?.useSaved(); }, onManageCredentials: this.onManageCredentials })
      }
      else if (this.host && this.connection.requiresInteraction) {
        SshConnectionPane({ host: this.host, state: this.connection, credentials: this.credentials,
          selectedCredentialId: this.connection.credentialId || '', credentialBusy: this.connection.credentialBusy || false,
          authActionLabel: this.localized($r('app.string.workspace_authenticate_and_read_workspace')), onConnect: () => this.refresh(), onCancel: () => this.handle?.connection.close(),
          onTrust: () => { this.handle?.connection.trust?.(); },
          onAuthenticate: (kind: string, secret: string, passphrase: string) => this.handle?.connection.authenticate?.(kind, secret, passphrase),
          onSelectCredential: (credential: CredentialInfo) => this.handle?.connection.selectCredential?.(credential.id, credential.kind),
          onUseSaved: () => { this.handle?.connection.useSaved?.(); }, onManageCredentials: this.onManageCredentials })
      } else {
        Column() { this.downloadStatus(); Column() { this.files() }.layoutWeight(1).width('100%') }.width('100%').height('100%').visibility(this.kind === 'tree' ? Visibility.Visible : Visibility.Hidden)
        Column() { this.changes() }.width('100%').height('100%').visibility(this.kind === 'diff' ? Visibility.Visible : Visibility.Hidden)
        Column() { this.history() }.width('100%').height('100%').visibility(this.kind === 'git' ? Visibility.Visible : Visibility.Hidden)
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
      .onSizeChange((_old: SizeOptions, size: SizeOptions) => { const width = Number(size.width); if (width > 0) this.widthValue = width; })
  }
}
