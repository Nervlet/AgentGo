import { localized } from '../../../shared/i18n/Localization';
import { WorkspaceService, GitBranchChoices } from './WorkspaceService';
import { AgentTurnChanges, AgentFileChange } from '../../../core/agent/AgentProtocol';
import { ApplicationWorkspaceController } from '../../../core/application/ApplicationWorkspace';
import { RemoteEntry, RemoteFile, GitChange, GitStatus, GitCommit, GitGraphRow, DiffLine, DiffScope, buildGitGraph, parseDiff, parentPath } from '../model/WorkspaceModels';
import { WorkspaceEditor, EditableWorkspaceFile } from './WorkspaceBackend';
export interface FileEditView {
  identity: number; open: boolean; loading: boolean; saving: boolean; text: string; original: string; revision: string;
  error: string; message: string; discardPending: boolean; blocked: boolean; standardSaveAccepted: boolean;
  conflict: boolean; remoteText: string;
}
/** Remembers that the user accepted the atomic-save limitations. */
export interface StandardSavePreference { accepted(): boolean; accept(): void; }
function copyFileEdit(edit: FileEditView): FileEditView {
  return { identity: edit.identity, open: edit.open, loading: edit.loading, saving: edit.saving, text: edit.text, original: edit.original, revision: edit.revision,
    error: edit.error, message: edit.message, discardPending: edit.discardPending, blocked: edit.blocked, standardSaveAccepted: edit.standardSaveAccepted,
    conflict: edit.conflict, remoteText: edit.remoteText };
}
function emptyFileEdit(): FileEditView {
  return { identity: 0, open: false, loading: false, saving: false, text: '', original: '', revision: '', error: '', message: '', discardPending: false, blocked: false,
    standardSaveAccepted: false, conflict: false, remoteText: '' };
}
export interface WorkspaceView {
  diffScope: DiffScope; turnId: string;
  edit: FileEditView;
  path: string; resolvedPath: string; rootPath: string; entries: RemoteEntry[]; directoryMore: boolean; directoryLoading: boolean; directoryError: string; directoryLoaded: boolean;
  filePath: string; fileAnchor: string; file?: RemoteFile; fileLoading: boolean; fileError: string; fileSource: boolean;
  repository: string; branch: string; changes: GitChange[]; changesLoading: boolean; changesError: string; changesLoaded: boolean;
  change?: GitChange; diff: DiffLine[]; diffLoading: boolean; diffError: string;
  historyRoot: string; ref: string; refs: string[]; graph: GitGraphRow[]; historyMore: boolean; historyLoading: boolean; historyError: string; historyLoaded: boolean;
  commit?: GitCommit; commitFiles: GitChange[]; commitLoading: boolean; commitError: string;
  commitChange?: GitChange; commitDiff: DiffLine[]; commitDiffLoading: boolean; commitDiffError: string;
}
export function emptyWorkspaceView(): WorkspaceView {
  return { diffScope: 'uncommitted', turnId: '', edit: emptyFileEdit(), path: '', resolvedPath: '', rootPath: '', entries: [], directoryMore: false, directoryLoading: false, directoryError: '', directoryLoaded: false,
    filePath: '', fileAnchor: '', fileLoading: false, fileError: '', fileSource: false, repository: '', branch: '', changes: [],
    changesLoading: false, changesError: '', changesLoaded: false,
    diff: [], diffLoading: false, diffError: '', historyRoot: '', ref: '', refs: [], graph: [], historyMore: false, historyLoading: false, historyError: '', historyLoaded: false,
    commitFiles: [], commitLoading: false, commitError: '', commitDiff: [], commitDiffLoading: false, commitDiffError: '' };
}
export class WorkspaceController implements ApplicationWorkspaceController {
  private static nextEditorIdentity: number = 0;
  view: WorkspaceView = emptyWorkspaceView();
  private listeners: Set<(view: WorkspaceView) => void> = new Set();
  private directoryRequest: number = 0;
  private fileRequest: number = 0;
  private fileConfined: boolean = false;
  private changesRequest: number = 0;
  private branchRequest: number = 0;
  private branchRead?: Promise<void>;
  private branchChanging: boolean = false;
  private diffRequest: number = 0;
  private turnSessionId: string = '';
  private readTurn?: (turnId?: string, path?: string) => Promise<AgentTurnChanges>;
  private historyRequest: number = 0;
  private commitRequest: number = 0;
  private commitDiffRequest: number = 0;
  private directoryLimit: number = 500;
  private historyOffset: number = 0;
  private historySnapshot?: string;
  private historyRetryMore: boolean = false;
  private historyCommits: GitCommit[] = [];
  private service: WorkspaceService;
  private editor?: WorkspaceEditor;
  private canEdit: () => boolean;
  private preference?: StandardSavePreference;
  private editRequest: number = 0;
  private editLeave?: () => void;
  constructor(service: WorkspaceService, editor?: WorkspaceEditor, canEdit: () => boolean = (): boolean => true,
    preference?: StandardSavePreference) {
    this.service = service; this.editor = editor; this.canEdit = canEdit; this.preference = preference;
  }
  hasFileEdits(): boolean { return this.view.edit.loading || this.view.edit.saving || this.view.edit.text !== this.view.edit.original; }
  retainsEditor(): boolean { return this.view.edit.open; }
  private leaveFile(action: () => void): boolean {
    if (this.view.edit.saving) { this.view.edit.error = localized($r('app.string.workspace_saving_or_verifying_please_wait_your_draft_is')); this.publish(); return false; }
    if (this.view.edit.open && this.view.edit.text !== this.view.edit.original) {
      this.editLeave = action; this.view.edit.discardPending = true; this.publish(); return false;
    }
    this.editRequest++; if (this.view.edit.loading) this.editor?.cancel();
    this.view.edit = emptyFileEdit(); this.editLeave = undefined; return true;
  }
  keepEditing(): void { this.editLeave = undefined; this.view.edit.discardPending = false; this.publish(); }
  discardAndContinue(): void {
    if (!this.view.edit.discardPending || this.view.edit.saving) return;
    const action = this.editLeave; this.editLeave = undefined; this.editRequest++; this.view.edit = emptyFileEdit(); this.publish(); action?.();
  }
  finishEditing(): void {
    if (!this.leaveFile(() => this.finishEditing())) return;
    this.publish(); this.reloadFile();
  }
  reloadEditor(): void {
    if (!this.leaveFile(() => this.reloadEditor())) return;
    this.beginEditing();
  }
  updateFileDraft(text: string, identity: number = this.view.edit.identity): void {
    if (identity !== this.view.edit.identity || !this.view.edit.open || this.view.edit.loading || !this.view.edit.revision) return;
    this.view.edit.text = text.replace(/\r\n/g, '\n'); this.view.edit.message = ''; this.publish();
  }
  async beginEditing(): Promise<void> {
    if (!this.editor || !this.view.filePath || this.view.fileLoading || this.view.edit.open || this.branchChanging) return;
    if (!this.canEdit()) { this.view.edit.error = localized($r('app.string.workspace_eight_editors_are_open_finish_editing_another_file')); this.publish(); return; }
    const path = this.view.filePath;
    const request = ++this.editRequest;
    this.fileRequest++; this.view.edit = emptyFileEdit(); this.view.edit.identity = ++WorkspaceController.nextEditorIdentity;
    this.view.edit.open = true; this.view.edit.loading = true; this.publish();
    try {
      const file = await this.editor.read(path);
      if (request !== this.editRequest || path !== this.view.filePath) return;
      this.view.edit.text = file.text; this.view.edit.original = file.text; this.view.edit.revision = file.revision;
      let accepted = false;
      try { accepted = !!this.preference && this.preference.accepted(); } catch (_) { accepted = false; }
      this.view.edit.standardSaveAccepted = accepted;
    } catch (error) { if (request === this.editRequest) this.view.edit.error = (error as Error).message; }
    finally { if (request === this.editRequest) { this.view.edit.loading = false; this.publish(); } }
  }
  private savedPreview(file: EditableWorkspaceFile): void {
    this.view.file = { path: this.view.filePath, text: file.text, size: file.size, binary: false, truncated: false };
    this.view.fileError = ''; this.view.edit.original = file.text; this.view.edit.revision = file.revision;
  }
  /** Persists the one-time acceptance so later editor sessions save without asking again. */
  confirmStandardSave(identity: number = this.view.edit.identity): void {
    if (identity !== this.view.edit.identity || !this.view.edit.open || this.view.edit.saving || this.view.edit.blocked) return;
    try { this.preference?.accept(); } catch (_) {}
    this.view.edit.standardSaveAccepted = true; this.publish();
  }
  async saveEditing(): Promise<void> {
    const edit = this.view.edit;
    if (!this.editor || !edit.open || !edit.revision || edit.loading || edit.saving || edit.blocked || edit.conflict ||
      !edit.standardSaveAccepted || edit.text === edit.original) return;
    const path = this.view.filePath;
    const text = edit.text;
    const revision = edit.revision;
    const request = ++this.editRequest;
    edit.saving = true; edit.error = ''; edit.message = ''; this.editLeave = undefined; edit.discardPending = false; this.publish();
    let failure = '';
    try {
      const file = await this.editor.save(path, revision, text);
      if (request !== this.editRequest || path !== this.view.filePath) return;
      this.savedPreview(file); this.view.edit.message = this.view.edit.text === file.text ? localized($r('app.string.workspace_saved_remotely')) : localized($r('app.string.workspace_submitted_content_saved_subsequent_changes_are_still_unsaved'));
      if (this.view.changesLoaded) this.status();
    } catch (error) {
      if (request === this.editRequest) failure = (error as Error).message;
    } finally { if (request === this.editRequest) { this.view.edit.saving = false; this.publish(); } }
    if (!failure || request !== this.editRequest || path !== this.view.filePath || !this.view.edit.open) return;
    this.view.edit.error = localized($r('app.string.workspace_save_unconfirmed_verifying'), failure); this.publish();
    await this.reconcileRemote(path, request, localized($r('app.string.workspace_save_unconfirmed_details'), failure));
  }
  /** Classifies the remote text against the draft and the last baseline after a failed save or an explicit check. */
  private async reconcileRemote(path: string, request: number, prefix: string): Promise<void> {
    if (!this.editor) return;
    try {
      const file = await this.editor.read(path);
      if (request !== this.editRequest || path !== this.view.filePath || !this.view.edit.open) return;
      const edit = this.view.edit;
      if (file.text === edit.text) {
        this.savedPreview(file); edit.conflict = false; edit.remoteText = ''; edit.error = '';
        edit.message = localized($r('app.string.workspace_save_receipt_was_not_confirmed_but_the_file'));
      } else if (file.text === edit.original) {
        edit.conflict = false; edit.remoteText = ''; edit.error = '';
        edit.message = localized($r('app.string.workspace_verify_original_version'), prefix);
      } else {
        edit.conflict = true; edit.remoteText = file.text;
        edit.error = localized($r('app.string.workspace_verify_remote_changed'), prefix);
      }
    } catch (error) {
      if (request === this.editRequest) this.view.edit.error = localized($r('app.string.workspace_verification_failed_details'), prefix, (error as Error).message);
    } finally { if (request === this.editRequest) this.publish(); }
  }
  /** Overwrites the changed remote file with the draft after re-reading its current revision. */
  async overwriteRemote(): Promise<void> {
    const edit = this.view.edit;
    if (!this.editor || !edit.open || !edit.conflict || edit.loading || edit.saving || edit.blocked) return;
    const path = this.view.filePath;
    const request = ++this.editRequest;
    this.view.edit.saving = true; this.view.edit.error = ''; this.view.edit.message = ''; this.publish();
    try {
      const remote = await this.editor.read(path);
      if (request !== this.editRequest || path !== this.view.filePath) return;
      if (remote.text === this.view.edit.text) {
        this.savedPreview(remote); this.view.edit.conflict = false; this.view.edit.remoteText = '';
        this.view.edit.message = localized($r('app.string.workspace_the_file_matches_your_draft_and_has_been'));
        return;
      }
      const file = await this.editor.save(path, remote.revision, this.view.edit.text);
      if (request !== this.editRequest || path !== this.view.filePath) return;
      this.savedPreview(file); this.view.edit.conflict = false; this.view.edit.remoteText = '';
      this.view.edit.message = this.view.edit.text === file.text ? localized($r('app.string.workspace_remote_file_overwritten')) : localized($r('app.string.workspace_remote_file_overwritten_subsequent_changes_are_still_unsaved'));
      if (this.view.changesLoaded) this.status();
    } catch (error) {
      if (request === this.editRequest) this.view.edit.error = localized($r('app.string.workspace_overwrite_unconfirmed_details'), (error as Error).message);
    } finally { if (request === this.editRequest) { this.view.edit.saving = false; this.publish(); } }
  }
  /** Discards the conflicting draft and reloads the remote file behind the usual discard confirmation. */
  discardConflict(): void {
    if (!this.view.edit.conflict || this.view.edit.saving) return;
    this.editLeave = (): void => { this.beginEditing(); };
    this.view.edit.discardPending = true; this.publish();
  }
  async checkEditedFile(): Promise<void> {
    if (!this.editor || !this.view.edit.open || this.view.edit.loading || this.view.edit.saving || this.view.edit.blocked) return;
    const request = ++this.editRequest;
    const path = this.view.filePath;
    this.view.edit.saving = true; this.view.edit.error = ''; this.view.edit.message = ''; this.publish();
    try {
      const file = await this.editor.read(path);
      if (request !== this.editRequest || path !== this.view.filePath) return;
      if (file.text === this.view.edit.text || file.text === this.view.edit.original) {
        this.savedPreview(file); this.view.edit.message = file.text === this.view.edit.text ? localized($r('app.string.workspace_the_file_matches_your_draft_and_has_been')) : localized($r('app.string.workspace_the_file_still_matches_its_original_version_you_2'));
        this.view.edit.conflict = false; this.view.edit.remoteText = '';
      } else {
        this.view.edit.conflict = true; this.view.edit.remoteText = file.text;
        this.view.edit.error = localized($r('app.string.workspace_the_file_has_other_changes_your_draft_is'));
      }
    } catch (error) { if (request === this.editRequest) this.view.edit.error = (error as Error).message; }
    finally { if (request === this.editRequest) { this.view.edit.saving = false; this.publish(); } }
  }
  invalidateEditor(): void {
    if (!this.view.edit.open) return;
    this.editRequest++; this.fileRequest++; this.editLeave = undefined;
    this.view.edit.identity = ++WorkspaceController.nextEditorIdentity;
    this.view.edit.loading = false; this.view.edit.saving = false; this.view.edit.discardPending = false;
    this.view.edit.standardSaveAccepted = false;
    this.view.edit.conflict = false; this.view.edit.remoteText = '';
    this.view.edit.blocked = true; this.view.edit.error = localized($r('app.string.workspace_connection_settings_changed_saving_the_old_draft_to')); this.publish();
  }
  inheritEditor(previous: WorkspaceController): void {
    this.view.edit = copyFileEdit(previous.view.edit); this.view.filePath = previous.view.filePath;
    this.fileConfined = previous.fileConfined; this.view.fileAnchor = previous.view.fileAnchor;
    previous.editRequest++; previous.view.edit = emptyFileEdit();
    this.invalidateEditor();
  }
  subscribe(listener: (view: WorkspaceView) => void): () => void { this.listeners.add(listener); listener(this.view); return () => this.listeners.delete(listener); }
  private publish(): void { this.view = copyWorkspaceView(this.view); this.listeners.forEach(listener => listener(this.view)); }
  activate(kind: string): void {
    if ((kind === 'tree') && !this.view.directoryLoaded && !this.view.directoryLoading) this.list();
    if (kind === 'diff' && !this.view.changesLoaded && !this.view.changesLoading) this.status();
    if (kind === 'git' && !this.view.historyLoaded && !this.view.historyLoading) this.history();
  }
  back(kind: string): boolean {
    if ((kind === 'tree') && this.view.edit.discardPending) { this.keepEditing(); return true; }
    if ((kind === 'tree') && (this.view.filePath || this.view.path)) { this.up(); return true; }
    if (kind === 'diff' && this.view.change) { this.closeChange(); return true; }
    if (kind === 'git' && this.view.commitChange) { this.closeCommitDiff(); return true; }
    if (kind === 'git' && this.view.commit) { this.closeCommit(); return true; }
    return false;
  }
  refresh(kind: string): void {
    if (kind === 'tree') { this.list(); this.reloadFile(); }
    if (kind === 'diff') this.status();
    if (kind === 'git') { this.history(); if (this.view.commit) this.openCommit(this.view.commit); }
  }
  refreshLoaded(): void {
    this.refreshBranch();
    if(this.view.directoryLoaded||this.view.directoryLoading)this.refresh('tree');
    if(this.view.changesLoaded||this.view.changesLoading)this.refresh('diff');
    if(this.view.historyLoaded||this.view.historyLoading)this.refresh('git');
  }
  async list(path: string = this.view.path, more: boolean = false): Promise<void> {
    const changed = path !== this.view.path;
    if (changed) {
      if (!this.leaveFile(() => { this.list(path, more); })) return;
      this.closeFile(); this.view.entries = []; this.directoryLimit = 500;
    }
    const request = ++this.directoryRequest;
    if (more) this.directoryLimit = Math.min(10000, this.directoryLimit + 500);
    this.view.path = path; this.view.directoryLoading = true; this.view.directoryError = ''; this.publish();
    try {
      const listing = await this.service.list(path, this.directoryLimit); if (request !== this.directoryRequest) return;
      this.view.entries = listing.entries; this.view.resolvedPath = listing.path;
      if (listing.path.startsWith('/')) {
        if (!path) this.view.rootPath = listing.path;
        else if (listing.path.endsWith('/' + path)) this.view.rootPath = listing.path.slice(0, -path.length - 1) || '/';
      }
      this.view.directoryMore = listing.more; this.view.directoryLoaded = true;
    } catch (error) { if (request === this.directoryRequest) this.view.directoryError = (error as Error).message; }
    finally { if (request === this.directoryRequest) { this.view.directoryLoading = false; this.publish(); } }
  }
  up(): void { if (this.view.filePath) this.closeFile(); else if (this.view.path) this.list(parentPath(this.view.path)); }
  reloadFile(): void {
    if (this.view.filePath) this.openFile(this.view.filePath, this.fileConfined, this.view.fileAnchor);
  }
  async openFile(path: string, confined: boolean = false, anchor: string = ''): Promise<void> {
    if (this.view.edit.open && path === this.view.filePath) return;
    if (!this.leaveFile(() => { this.openFile(path, confined, anchor); })) return;
    const request = ++this.fileRequest;
    if (path !== this.view.filePath) this.view.fileSource = false;
    this.fileConfined = confined; this.view.fileAnchor = anchor;
    this.view.filePath = path; this.view.file = undefined; this.view.fileError = ''; this.view.fileLoading = true; this.publish();
    try {
      const file = await this.service.file(path, true, (): boolean => request === this.fileRequest, confined);
      if (request === this.fileRequest) this.view.file = file;
    }
    catch (error) { if (request === this.fileRequest) this.view.fileError = (error as Error).message; }
    finally { if (request === this.fileRequest) { this.view.fileLoading = false; this.publish(); } }
  }
  closeFile(): void {
    if (!this.leaveFile(() => this.closeFile())) return;
    this.fileRequest++; this.fileConfined = false; this.view.fileAnchor = '';
    this.view.filePath = ''; this.view.file = undefined; this.view.fileLoading = false; this.view.fileError = ''; this.publish();
  }
  toggleFileSource(): void { this.view.fileSource = !this.view.fileSource; this.publish(); }
  branches(): Promise<GitBranchChoices> { return this.service.branches(); }
  async switchBranch(ref: string, currentRef: string, head: string): Promise<void> {
    if (this.hasFileEdits()) throw new Error(localized($r('app.string.workspace_the_file_has_unsaved_changes_or_an_edit')));
    if (this.view.edit.open) { this.editRequest++; this.view.edit = emptyFileEdit(); this.publish(); }
    if (this.branchChanging) throw new Error(localized($r('app.string.workspace_switching_branches_please_wait')));
    this.branchChanging = true;
    try {
      await this.service.switchBranch(ref, currentRef, head);
      const refreshDirectory = this.view.directoryLoaded || this.view.directoryLoading;
      const refreshChanges = this.view.changesLoaded || this.view.changesLoading;
      const refreshHistory = this.view.historyLoaded || this.view.historyLoading;
      // Invalidate every outstanding read before refreshing the shared workspace.
      this.branchRequest++; this.branchRead = undefined;
      this.directoryRequest++; this.fileRequest++; this.changesRequest++; this.diffRequest++;
      this.historyRequest++; this.commitRequest++; this.commitDiffRequest++;
      this.view.directoryLoading = false; this.view.fileLoading = false; this.view.changesLoading = false;
      this.view.historyLoading = false; this.view.commitLoading = false; this.view.commitDiffLoading = false;
      this.closeChange(); this.closeCommit();
      await this.refreshBranch();
      if (refreshDirectory) this.list();
      this.reloadFile();
      if (refreshChanges) this.status();
      if (refreshHistory) this.history(false);
    } finally { this.branchChanging = false; }
  }
  refreshBranch(): Promise<void> {
    if (this.branchRead) return this.branchRead;
    const request = ++this.branchRequest;
    const read = (async (): Promise<void> => {
      let branch = '';
      let directory = '';
      try { const context = await this.service.context(); branch = context.branch; directory = context.directory; } catch (_) {}
      if (request === this.branchRequest && (this.view.branch !== branch || (directory && this.view.rootPath !== directory))) {
        this.view.branch = branch;
        if (directory) this.view.rootPath = directory;
        this.publish();
      }
    })();
    this.branchRead = read;
    read.finally(() => { if (this.branchRead === read) this.branchRead = undefined; });
    return read;
  }
  setTurnContext(sessionId: string, read: (turnId?: string, path?: string) => Promise<AgentTurnChanges>): void {
    this.readTurn = read;
    if (sessionId === this.turnSessionId) return;
    this.turnSessionId = sessionId; this.view.turnId = '';
    if (this.view.diffScope === 'current_turn') {
      this.changesRequest++; this.closeChange(); this.view.changes = []; this.view.changesLoaded = false;
      this.view.changesLoading = false; this.view.changesError = ''; this.publish();
    }
  }
  async selectDiffScope(scope: DiffScope): Promise<void> {
    if (scope === this.view.diffScope) return;
    this.view.diffScope = scope; this.diffRequest++; this.view.diff = []; this.view.diffError = '';
    await this.status();
  }
  async openTurn(turnId: string, path: string): Promise<void> {
    this.view.diffScope = 'current_turn'; this.view.turnId = turnId;
    this.view.change = { id: 'current_turn:' + path, path, previousPath: '', status: '', scope: 'current_turn' };
    this.diffRequest++; this.view.diff = []; this.view.diffError = '';
    await this.status();
  }
  async status(): Promise<void> {
    const request = ++this.changesRequest;
    this.view.changesLoading = true; this.view.changesError = ''; this.publish();
    try {
      let status: GitStatus;
      if (this.view.diffScope === 'current_turn') {
        if (!this.readTurn) throw new Error(localized($r('app.string.workspace_select_a_session_first')));
        const turn = await this.readTurn(this.view.turnId || undefined);
        if (request !== this.changesRequest) return;
        this.view.turnId = turn.turnId;
        if (turn.state !== 'completed') throw new Error(turn.error || localized($r('app.string.workspace_this_turn_is_still_running_the_full_diff')));
        status = { root: turn.root, branch: this.view.branch, changes: turn.files.map((file: AgentFileChange): GitChange =>
          ({ id: 'current_turn:' + file.path, path: file.path, previousPath: file.previousPath, status: file.status, scope: 'current_turn',
            added: file.added, removed: file.removed, binary: file.binary })) };
      } else status = await this.service.status(this.view.diffScope);
      if (request !== this.changesRequest) return;
      this.branchRequest++;
      this.view.repository = status.root; this.view.branch = status.branch; this.view.changes = status.changes; this.view.changesLoaded = true;
      const selected = this.view.change ? status.changes.find((change: GitChange) => change.path === this.view.change?.path) : undefined;
      if (selected) this.openChange(selected);
      else {
        this.diffRequest++;
        if (this.view.change) this.view.change = { id: this.view.diffScope + ':' + this.view.change.path, path: this.view.change.path,
          previousPath: '', status: '', scope: this.view.diffScope === 'unstaged' ? 'working' : this.view.diffScope };
        this.view.diff = []; this.view.diffLoading = false; this.view.diffError = '';
      }
    } catch (error) {
      if (request === this.changesRequest) {
        this.view.changesError = (error as Error).message; this.view.changes = [];
        if (this.view.change) { this.diffRequest++; this.view.diffLoading = false; this.view.diffError = this.view.changesError; }
      }
    }
    finally { if (request === this.changesRequest) { this.view.changesLoading = false; this.publish(); } }
  }
  async openChange(change: GitChange): Promise<void> {
    const request = ++this.diffRequest;
    this.view.change = change; this.view.diff = []; this.view.diffError = ''; this.view.diffLoading = true; this.publish();
    try {
      let text: string;
      if (change.scope === 'current_turn') {
        if (!this.readTurn) throw new Error(localized($r('app.string.workspace_select_a_session_first')));
        const result = await this.readTurn(this.view.turnId, change.path);
        if (result.state !== 'completed') throw new Error(result.error || localized($r('app.string.workspace_the_diff_for_this_turn_has_not_been')));
        text = (result.patch ?? '') + (result.truncated ? localized($r('app.string.workspace_n_n_large_diff_previewing_only_the_first')) : '');
      } else text = await this.service.diff(change);
      if (request === this.diffRequest) this.view.diff = parseDiff(text);
    }
    catch (error) { if (request === this.diffRequest) this.view.diffError = (error as Error).message; }
    finally { if (request === this.diffRequest) { this.view.diffLoading = false; this.publish(); } }
  }
  closeChange(): void { this.diffRequest++; this.view.change = undefined; this.view.diff = []; this.view.diffLoading = false; this.publish(); }
  retryHistory(): Promise<void> { return this.history(this.historyRetryMore); }
  async history(more: boolean = false, ref: string = this.view.ref): Promise<void> {
    const request = ++this.historyRequest;
    if (ref !== this.view.ref) {
      more = false; this.historyCommits = []; this.historyOffset = 0; this.historySnapshot = undefined;
      this.view.graph = []; this.view.historyMore = false; this.view.historyLoaded = false; this.closeCommit();
    }
    if (more && (!this.view.historyLoaded || !this.view.historyMore)) more = false;
    let offset = more ? this.historyOffset : 0;
    this.historyRetryMore = more;
    this.view.ref = ref; this.view.historyLoading = true; this.view.historyError = ''; this.publish();
    try {
      let history = await this.service.history(40, ref, offset); if (request !== this.historyRequest) return;
      if (more && this.historySnapshot !== undefined && history.snapshot !== undefined && this.historySnapshot !== history.snapshot) {
        // A moving branch changes --skip positions. Replace the page sequence instead of mixing histories.
        more = false; offset = 0; this.historyRetryMore = false;
        history = await this.service.history(40, ref, offset); if (request !== this.historyRequest) return;
      }
      this.view.historyRoot = history.root; this.view.refs = history.refs;
      const previous = more ? this.historyCommits : [];
      this.historyCommits = previous.concat(history.commits.filter((commit: GitCommit) => !previous.some((item: GitCommit) => item.hash === commit.hash)));
      this.historyOffset = offset + history.commits.length; this.historySnapshot = history.snapshot;
      this.view.graph = buildGitGraph(this.historyCommits);
      this.view.historyMore = history.more; this.view.historyLoaded = true;
    } catch (error) { if (request === this.historyRequest) this.view.historyError = (error as Error).message; }
    finally { if (request === this.historyRequest) { this.view.historyLoading = false; this.publish(); } }
  }
  async openCommit(commit: GitCommit): Promise<void> {
    const request = ++this.commitRequest; this.closeCommitDiff();
    this.view.commit = commit; this.view.commitFiles = []; this.view.commitError = ''; this.view.commitLoading = true; this.publish();
    try { const files = await this.service.commitFiles(commit); if (request === this.commitRequest) this.view.commitFiles = files; }
    catch (error) { if (request === this.commitRequest) this.view.commitError = (error as Error).message; }
    finally { if (request === this.commitRequest) { this.view.commitLoading = false; this.publish(); } }
  }
  async openCommitDiff(change: GitChange): Promise<void> {
    const commit = this.view.commit; if (!commit) return;
    const request = ++this.commitDiffRequest;
    this.view.commitChange = change; this.view.commitDiff = []; this.view.commitDiffError = ''; this.view.commitDiffLoading = true; this.publish();
    try { const text = await this.service.diff(change, commit); if (request === this.commitDiffRequest) this.view.commitDiff = parseDiff(text); }
    catch (error) { if (request === this.commitDiffRequest) this.view.commitDiffError = (error as Error).message; }
    finally { if (request === this.commitDiffRequest) { this.view.commitDiffLoading = false; this.publish(); } }
  }
  closeCommitDiff(): void { this.commitDiffRequest++; this.view.commitChange = undefined; this.view.commitDiff = []; this.view.commitDiffLoading = false; this.publish(); }
  closeCommit(): void { this.commitRequest++; this.closeCommitDiff(); this.view.commit = undefined; this.view.commitFiles = []; this.view.commitLoading = false; this.publish(); }
}

function copyWorkspaceView(view: WorkspaceView): WorkspaceView {
  return {
    diffScope: view.diffScope, turnId: view.turnId,
    edit: copyFileEdit(view.edit),
    path: view.path,
    resolvedPath: view.resolvedPath,
    rootPath: view.rootPath,
    entries: view.entries,
    directoryMore: view.directoryMore,
    directoryLoading: view.directoryLoading,
    directoryError: view.directoryError,
    directoryLoaded: view.directoryLoaded,
    filePath: view.filePath,
    fileAnchor: view.fileAnchor,
    file: view.file,
    fileLoading: view.fileLoading,
    fileError: view.fileError,
    fileSource: view.fileSource,
    repository: view.repository,
    branch: view.branch,
    changes: view.changes,
    changesLoading: view.changesLoading,
    changesError: view.changesError,
    changesLoaded: view.changesLoaded,
    change: view.change,
    diff: view.diff,
    diffLoading: view.diffLoading,
    diffError: view.diffError,
    historyRoot: view.historyRoot,
    ref: view.ref,
    refs: view.refs,
    graph: view.graph,
    historyMore: view.historyMore,
    historyLoading: view.historyLoading,
    historyError: view.historyError,
    historyLoaded: view.historyLoaded,
    commit: view.commit,
    commitFiles: view.commitFiles,
    commitLoading: view.commitLoading,
    commitError: view.commitError,
    commitChange: view.commitChange,
    commitDiff: view.commitDiff,
    commitDiffLoading: view.commitDiffLoading,
    commitDiffError: view.commitDiffError
  };
}
