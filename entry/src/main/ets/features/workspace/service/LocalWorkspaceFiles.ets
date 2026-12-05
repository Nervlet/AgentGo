import { localized } from '../../../shared/i18n/Localization';
import { util } from '@kit.ArkTS';
import { LocalFilesRuntime } from '../../../core/files/LocalFilesRuntime';
import { localWorkspacePath, LocalFileEntry } from '../../../core/files/LocalWorkspaceModels';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { WorkspaceConnection, WorkspaceFileSource, WorkspaceEditor, EditableWorkspaceFile } from './WorkspaceBackend';
import { RemoteDirectory, RemoteEntry, RemoteFile } from '../model/WorkspaceModels';
import { relativePath } from './WorkspaceService';

export class LocalWorkspaceFiles implements WorkspaceConnection, WorkspaceFileSource, WorkspaceEditor {
  private directory: string;
  state: SshConnectionState = { phase: 'ready', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  constructor(directory: string) { this.directory = localWorkspacePath(directory); }
  private path(relative: string): string { return localWorkspacePath(this.directory + (relative ? '/' + relativePath(relative) : '')); }
  private text(content: string): string { return content.replace(/^\uFEFF/, '').replace(/\r\n/g, '\n'); }
  async list(path: string, limit: number): Promise<RemoteDirectory> {
    const value = await LocalFilesRuntime.store().list(this.path(path), 0, limit);
    return { path: value.path, more: value.nextOffset !== undefined,
      entries: value.entries.map((entry: LocalFileEntry): RemoteEntry => ({ name: entry.name,
        path: entry.path.slice(this.directory.length + 1), kind: entry.directory ? 'directory' : 'file' })) };
  }
  async documentImage(path: string, limit: number): Promise<Uint8Array | undefined> {
    return LocalFilesRuntime.store().documentImage(this.path(path), limit);
  }
  async file(path: string, images: boolean = false): Promise<RemoteFile> {
    const value = await LocalFilesRuntime.store().preview(this.path(path), images);
    return { path, text: value.text, size: value.size, binary: value.binary, truncated: value.truncated, imageSource: value.imageSource };
  }
  async read(path: string): Promise<EditableWorkspaceFile> {
    const value = await LocalFilesRuntime.store().read(this.path(path));
    if (!value.exists) throw new Error(localized($r('app.string.workspace_the_file_no_longer_exists_refresh_the_folder')));
    return { text: this.text(value.content), revision: value.revision.slice(7), size: value.content ? new util.TextEncoder().encodeInto(value.content).length : 0 };
  }
  async save(path: string, revision: string, text: string): Promise<EditableWorkspaceFile> {
    const current = await LocalFilesRuntime.store().read(this.path(path));
    if (current.revision !== 'sha256:' + revision) throw new Error(localized($r('app.string.workspace_the_file_has_changed_reload_and_merge_the')));
    const crlf = current.content.includes('\r\n') && !current.content.replace(/\r\n/g, '').includes('\n');
    const content = (current.content.startsWith('\uFEFF') ? '\uFEFF' : '') + (crlf ? text.replace(/\n/g, '\r\n') : text);
    const value = await LocalFilesRuntime.store().write(this.path(path), content, current.revision);
    return { text: this.text(value.content), revision: value.revision.slice(7), size: content ? new util.TextEncoder().encodeInto(content).length : 0 };
  }
  subscribe(listener: (state: SshConnectionState) => void): () => void { listener(this.state); return (): void => {}; }
  cancel(): void {}
  close(): void {}
}
