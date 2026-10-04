import { LocalWorkspaceStore } from '../../../core/files/LocalWorkspaceStore';
import { LOCAL_WORKSPACE_ROOT, LocalFileEntry, LocalFileDocument, localChild, localParent } from '../../../core/files/LocalWorkspaceModels';
export interface LocalEditor {
  path: string; content: string; draft: string; revision: string; editing: boolean; error: string;
}
export interface LocalWorkspaceView {
  directory: string; entries: LocalFileEntry[]; nextOffset?: number; selected?: LocalEditor;
  busy: boolean; error: string; notice: string; query: string; creation: string; name: string;
}
export class LocalWorkspaceController {
  private store: LocalWorkspaceStore;
  private state: LocalWorkspaceView = { directory: LOCAL_WORKSPACE_ROOT, entries: [], busy: false, error: '', notice: '', query: '', creation: '', name: '' };
  private editors: Map<string, LocalEditor> = new Map<string, LocalEditor>();
  private listeners: Set<(view: LocalWorkspaceView) => void> = new Set<(view: LocalWorkspaceView) => void>();
  private unsubscribe: () => void;
  listScroll: number = 0;
  constructor(store: LocalWorkspaceStore) {
    this.store = store;
    this.unsubscribe = store.subscribe((): void => { if (!this.state.busy) this.refreshEntries(); });
  }
  view(): LocalWorkspaceView {
    return { directory: this.state.directory, entries: this.state.entries, nextOffset: this.state.nextOffset, selected: this.state.selected,
      busy: this.state.busy, error: this.state.error, notice: this.state.notice, query: this.state.query, creation: this.state.creation, name: this.state.name };
  }
  private async refreshEntries(): Promise<void> {
    const directory = this.state.directory;
    try {
      const result = await this.store.list(directory);
      if (directory !== this.state.directory || this.state.busy) return;
      this.state.entries = result.entries; this.state.nextOffset = result.nextOffset; this.emit();
    } catch (_) {}
  }
  subscribe(listener: (view: LocalWorkspaceView) => void): () => void {
    this.listeners.add(listener); listener(this.view()); return (): void => { this.listeners.delete(listener); };
  }
  private emit(): void { this.listeners.forEach((listener: (view: LocalWorkspaceView) => void): void => listener(this.view())); }
  private async run(action: () => Promise<void>): Promise<void> {
    if (this.state.busy) return;
    this.state.busy = true; this.state.error = ''; this.state.notice = ''; this.emit();
    try { await action(); } catch (error) { this.state.error = (error as Error).message || '操作未完成，请重试'; }
    finally { this.state.busy = false; this.emit(); }
  }
  private async load(append: boolean = false): Promise<void> {
    const result = await this.store.list(this.state.directory, append ? this.state.nextOffset : 0);
    this.state.entries = append ? this.state.entries.concat(result.entries) : result.entries;
    this.state.nextOffset = result.nextOffset;
  }
  refresh(): Promise<void> { return this.run(async (): Promise<void> => { await this.load(); }); }
  more(): Promise<void> { return this.run(async (): Promise<void> => { await this.load(true); }); }
  navigate(directory: string): Promise<void> {
    return this.run(async (): Promise<void> => {
      const result = await this.store.list(directory);
      this.state.directory = result.path; this.state.entries = result.entries; this.state.nextOffset = result.nextOffset;
      this.state.selected = undefined; this.state.query = ''; this.listScroll = 0;
    });
  }
  private makeRoom(): void {
    if (this.editors.size >= 8) {
      const removable = Array.from(this.editors.values()).find((editor: LocalEditor): boolean => editor.draft === editor.content);
      if (!removable) throw new Error('已有 8 个未保存的文件，请先保存其中一个');
      this.editors.delete(removable.path);
    }
  }
  open(entry: LocalFileEntry): Promise<void> {
    if (entry.directory) return this.navigate(entry.path);
    return this.run(async (): Promise<void> => {
      const existing = this.editors.get(entry.path);
      if (existing) { this.state.selected = existing; return; }
      this.makeRoom();
      const editor: LocalEditor = { path: entry.path, content: '', draft: '', revision: '', editing: false, error: '' };
      try {
        const doc = await this.store.read(entry.path);
        if (!doc.exists) throw new Error('文件已不存在');
        editor.content = doc.content; editor.draft = doc.content; editor.revision = doc.revision;
      } catch (error) { editor.error = (error as Error).message; }
      this.editors.set(entry.path, editor); this.state.selected = editor;
    });
  }
  query(value: string): void { this.state.query = value; this.emit(); }
  startCreation(kind: string): void { this.state.creation = kind; this.state.name = ''; this.state.error = ''; this.emit(); }
  name(value: string): void { this.state.name = value; this.emit(); }
  cancelCreation(): void { this.state.creation = ''; this.state.name = ''; this.state.error = ''; this.emit(); }
  create(): Promise<void> {
    return this.run(async (): Promise<void> => {
      const path = localChild(this.state.directory, this.state.name);
      if (this.state.creation === 'directory') await this.store.mkdir(path);
      else {
        this.makeRoom();
        const doc = await this.store.write(path, '', 'missing');
        const editor: LocalEditor = { path, content: '', draft: '', revision: doc.revision, editing: true, error: '' };
        this.editors.set(path, editor); this.state.selected = editor;
      }
      this.state.creation = ''; this.state.name = ''; await this.load();
    });
  }
  edit(): void { if (this.state.selected) this.state.selected.editing = true; this.emit(); }
  draft(value: string): void { if (this.state.selected) this.state.selected.draft = value; this.emit(); }
  dirty(): boolean { const editor = this.state.selected; return !!editor && editor.draft !== editor.content; }
  save(): Promise<void> {
    return this.run(async (): Promise<void> => {
      const editor = this.state.selected; if (!editor) return;
      const doc = await this.store.write(editor.path, editor.draft, editor.revision);
      editor.content = doc.content; editor.revision = doc.revision; editor.editing = false; this.state.notice = '已保存'; await this.load();
    });
  }
  reload(): Promise<void> {
    return this.run(async (): Promise<void> => {
      const editor = this.state.selected; if (!editor) return;
      const doc = await this.store.read(editor.path);
      if (!doc.exists) throw new Error('文件已不存在');
      editor.content = doc.content; editor.draft = doc.content; editor.revision = doc.revision; editor.error = ''; editor.editing = false;
    });
  }
  back(): boolean {
    if (this.state.busy) return true;
    if (this.state.creation) { this.cancelCreation(); return true; }
    if (this.state.selected) { this.state.selected = undefined; this.state.error = ''; this.emit(); return true; }
    if (this.state.directory !== LOCAL_WORKSPACE_ROOT) { this.navigate(localParent(this.state.directory)); return true; }
    return false;
  }
  importFiles(): Promise<void> {
    return this.run(async (): Promise<void> => {
      try { const paths = await this.store.importFiles(this.state.directory); if (paths.length) this.state.notice = '已导入 ' + paths.length + ' 个文件'; }
      finally { await this.load(); }
    });
  }
  exportFile(): Promise<void> {
    return this.run(async (): Promise<void> => {
      const editor = this.state.selected; if (!editor) return;
      if (editor.draft !== editor.content) throw new Error('请先保存修改，再导出');
      if (await this.store.exportFile(editor.path)) this.state.notice = '已导出';
    });
  }
  dispose(): void { this.unsubscribe(); this.listeners.clear(); }
}
