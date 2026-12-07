import { RemoteDirectorySource, RemoteEntry } from '../../workspace/model/WorkspaceModels';
export interface DirectoryPickerSnapshot {
  requestedPath: string; path: string; entries: RemoteEntry[]; loading: boolean; error: string; more: boolean;
  creating: boolean; createError: string;
}
export function emptyDirectoryPicker(): DirectoryPickerSnapshot {
  return { requestedPath: '~', path: '', entries: [], loading: false, error: '', more: false, creating: false, createError: '' };
}
export function directoryParent(path: string): string {
  const cleaned = path.replace(/\/+$/, '') || '/';
  if (cleaned === '/' || cleaned === '~') return cleaned;
  return cleaned.slice(0, cleaned.lastIndexOf('/')) || '/';
}
export function selectableDirectory(view: DirectoryPickerSnapshot): boolean {
  return !view.loading && !view.creating && !view.error && view.path.startsWith('/') && !/[\r\n\0]/.test(view.path);
}
export class DirectoryPickerState {
  view: DirectoryPickerSnapshot = emptyDirectoryPicker();
  private generation: number = 0;
  private limit: number = 500;
  private source: RemoteDirectorySource;
  private changed: (view: DirectoryPickerSnapshot) => void;
  constructor(source: RemoteDirectorySource, changed: (view: DirectoryPickerSnapshot) => void) { this.source = source; this.changed = changed; }
  private publish(): void {
    this.view = { requestedPath: this.view.requestedPath, path: this.view.path, entries: this.view.entries,
      loading: this.view.loading, error: this.view.error, more: this.view.more, creating: this.view.creating, createError: this.view.createError };
    this.changed(this.view);
  }
  async open(path: string = this.view.requestedPath, more: boolean = false): Promise<void> {
    if (this.view.creating) return;
    const generation = ++this.generation;
    if (path !== this.view.requestedPath) { this.limit = 500; this.view.entries = []; }
    if (more) this.limit = Math.min(10000, this.limit + 500);
    this.view.requestedPath = path; this.view.path = ''; this.view.loading = true; this.view.error = ''; this.publish();
    try {
      const result = await this.source.directories(path, this.limit); if (generation !== this.generation) return;
      this.view.path = result.path; this.view.entries = result.entries; this.view.more = result.more;
    } catch (error) { if (generation === this.generation) this.view.error = (error as Error).message; }
    finally { if (generation === this.generation) { this.view.loading = false; this.publish(); } }
  }
  clearCreateError(): void {
    if (this.view.createError) { this.view.createError = ''; this.publish(); }
  }
  async create(name: string): Promise<boolean> {
    if (!selectableDirectory(this.view)) return false;
    const parent = this.view.path;
    const generation = ++this.generation;
    this.view.creating = true; this.view.createError = ''; this.publish();
    let path: string;
    try { path = await this.source.createDirectory(parent, name); }
    catch (error) {
      if (generation === this.generation) {
        this.view.creating = false; this.view.createError = (error as Error).message; this.publish();
      }
      return false;
    }
    if (generation !== this.generation) return false;
    this.view.creating = false;
    await this.open(path);
    return generation + 1 === this.generation;
  }
  cancel(): void { this.generation++; }
}
