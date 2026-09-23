import { RemoteWorkspaceService, GitBranchChoices } from './RemoteWorkspaceService';
import { RemoteEntry, RemoteFile, GitChange, GitCommit, GitGraphRow, DiffLine, buildGitGraph, parseDiff, parentPath } from '../model/RemoteWorkspaceModels';
export interface WorkspaceView {
  path: string; resolvedPath: string; rootPath: string; entries: RemoteEntry[]; directoryMore: boolean; directoryLoading: boolean; directoryError: string; directoryLoaded: boolean;
  filePath: string; file?: RemoteFile; fileLoading: boolean; fileError: string;
  repository: string; branch: string; changes: GitChange[]; changesLoading: boolean; changesError: string; changesLoaded: boolean;
  change?: GitChange; diff: DiffLine[]; diffLoading: boolean; diffError: string;
  historyRoot: string; ref: string; refs: string[]; graph: GitGraphRow[]; historyMore: boolean; historyLoading: boolean; historyError: string; historyLoaded: boolean;
  commit?: GitCommit; commitFiles: GitChange[]; commitLoading: boolean; commitError: string;
  commitChange?: GitChange; commitDiff: DiffLine[]; commitDiffLoading: boolean; commitDiffError: string;
}
export function emptyWorkspaceView(): WorkspaceView {
  return { path: '', resolvedPath: '', rootPath: '', entries: [], directoryMore: false, directoryLoading: false, directoryError: '', directoryLoaded: false,
    filePath: '', fileLoading: false, fileError: '', repository: '', branch: '', changes: [], changesLoading: false, changesError: '', changesLoaded: false,
    diff: [], diffLoading: false, diffError: '', historyRoot: '', ref: '', refs: [], graph: [], historyMore: false, historyLoading: false, historyError: '', historyLoaded: false,
    commitFiles: [], commitLoading: false, commitError: '', commitDiff: [], commitDiffLoading: false, commitDiffError: '' };
}
export class RemoteWorkspaceController {
  view: WorkspaceView = emptyWorkspaceView();
  private listeners: Set<(view: WorkspaceView) => void> = new Set();
  private directoryRequest: number = 0;
  private fileRequest: number = 0;
  private changesRequest: number = 0;
  private branchRequest: number = 0;
  private branchRead?: Promise<void>;
  private branchChanging: boolean = false;
  private diffRequest: number = 0;
  private historyRequest: number = 0;
  private commitRequest: number = 0;
  private commitDiffRequest: number = 0;
  private directoryLimit: number = 500;
  private historyOffset: number = 0;
  private historySnapshot?: string;
  private historyRetryMore: boolean = false;
  private historyCommits: GitCommit[] = [];
  private service: RemoteWorkspaceService;
  constructor(service: RemoteWorkspaceService) { this.service = service; }
  subscribe(listener: (view: WorkspaceView) => void): () => void { this.listeners.add(listener); listener(this.view); return () => this.listeners.delete(listener); }
  private publish(): void { this.view = copyWorkspaceView(this.view); this.listeners.forEach(listener => listener(this.view)); }
  activate(kind: string): void {
    if ((kind === 'tree' || kind === 'file') && !this.view.directoryLoaded && !this.view.directoryLoading) this.list();
    if (kind === 'diff' && !this.view.changesLoaded && !this.view.changesLoading) this.status();
    if (kind === 'git' && !this.view.historyLoaded && !this.view.historyLoading) this.history();
  }
  back(kind: string): boolean {
    if ((kind === 'tree' || kind === 'file') && (this.view.filePath || this.view.path)) { this.up(); return true; }
    if (kind === 'diff' && this.view.change) { this.closeChange(); return true; }
    if (kind === 'git' && this.view.commitChange) { this.closeCommitDiff(); return true; }
    if (kind === 'git' && this.view.commit) { this.closeCommit(); return true; }
    return false;
  }
  refresh(kind: string): void {
    if (kind === 'tree' || kind === 'file') { this.list(); if (this.view.filePath) this.openFile(this.view.filePath); }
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
    const request = ++this.directoryRequest, changed = path !== this.view.path;
    if (changed) { this.closeFile(); this.view.entries = []; this.directoryLimit = 500; }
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
  async openFile(path: string): Promise<void> {
    const request = ++this.fileRequest;
    this.view.filePath = path; this.view.file = undefined; this.view.fileError = ''; this.view.fileLoading = true; this.publish();
    try { const file = await this.service.file(path); if (request === this.fileRequest) this.view.file = file; }
    catch (error) { if (request === this.fileRequest) this.view.fileError = (error as Error).message; }
    finally { if (request === this.fileRequest) { this.view.fileLoading = false; this.publish(); } }
  }
  closeFile(): void { this.fileRequest++; this.view.filePath = ''; this.view.file = undefined; this.view.fileLoading = false; this.view.fileError = ''; this.publish(); }
  branches(): Promise<GitBranchChoices> { return this.service.branches(); }
  async switchBranch(ref: string, currentRef: string, head: string): Promise<void> {
    if (this.branchChanging) throw new Error('正在切换分支，请稍后');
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
      if (this.view.filePath) this.openFile(this.view.filePath);
      if (refreshChanges) this.status();
      if (refreshHistory) this.history(false);
    } finally { this.branchChanging = false; }
  }
  refreshBranch(): Promise<void> {
    if (this.branchRead) return this.branchRead;
    const request = ++this.branchRequest;
    const read = (async (): Promise<void> => {
      let branch = '', directory = '';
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
  async status(): Promise<void> {
    const request = ++this.changesRequest;
    this.view.changesLoading = true; this.view.changesError = ''; this.publish();
    try {
      const status = await this.service.status(); if (request !== this.changesRequest) return;
      this.branchRequest++;
      this.view.repository = status.root; this.view.branch = status.branch; this.view.changes = status.changes; this.view.changesLoaded = true;
      const selected = this.view.change ? status.changes.find((change: GitChange) => change.id === this.view.change?.id) : undefined;
      if (selected) this.openChange(selected);
      else { this.diffRequest++; this.view.change = undefined; this.view.diff = []; this.view.diffLoading = false; this.view.diffError = ''; }
    } catch (error) { if (request === this.changesRequest) this.view.changesError = (error as Error).message; }
    finally { if (request === this.changesRequest) { this.view.changesLoading = false; this.publish(); } }
  }
  async openChange(change: GitChange): Promise<void> {
    const request = ++this.diffRequest;
    this.view.change = change; this.view.diff = []; this.view.diffError = ''; this.view.diffLoading = true; this.publish();
    try { const text = await this.service.diff(change); if (request === this.diffRequest) this.view.diff = parseDiff(text); }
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
    path: view.path,
    resolvedPath: view.resolvedPath,
    rootPath: view.rootPath,
    entries: view.entries,
    directoryMore: view.directoryMore,
    directoryLoading: view.directoryLoading,
    directoryError: view.directoryError,
    directoryLoaded: view.directoryLoaded,
    filePath: view.filePath,
    file: view.file,
    fileLoading: view.fileLoading,
    fileError: view.fileError,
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
