import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { fileIo, picker, fileUri } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { AppToolArgs } from '../agent/local/LocalAgentProtocol';
import { IMAGE_PREVIEW_BYTES, imagePreviewMime } from './FilePreview';
import { LOCAL_WORKSPACE_ROOT, LOCAL_TEXT_LIMIT, LOCAL_IMPORT_LIMIT, LocalFileEntry, LocalDirectory,
  LocalFileDocument, LocalFileMatch, LocalFileSearch, localWorkspacePath, localParent, localChild, replaceLocalText } from './LocalWorkspaceModels';

export interface LocalFilePreview { size: number; binary: boolean; truncated: boolean; text: string; imageSource?: string; }

/** One serialized gateway for UI, tools and imports, with compare-before-replace writes. */
export class LocalWorkspaceStore {
  private context: common.UIAbilityContext;
  private root: string;
  private tail: Promise<void> = Promise.resolve();
  private listeners: Set<() => void> = new Set<() => void>();
  constructor(context: common.UIAbilityContext) {
    this.context = context; this.root = context.filesDir + '/local-workspace';
  }
  subscribe(listener: () => void): () => void { this.listeners.add(listener); return (): void => { this.listeners.delete(listener); }; }
  private changed(): void { this.listeners.forEach((listener: () => void): void => listener()); }
  private serial<T>(operation: () => Promise<T>): Promise<T> {
    const result = this.tail.then(operation); this.tail = result.then((): void => {}, (): void => {}); return result;
  }
  private native(input: string, allowMissing: boolean = false): string {
    const path = localWorkspacePath(input);
    const parts = path.slice(LOCAL_WORKSPACE_ROOT.length).split('/').filter((value: string): boolean => !!value);
    let current = this.root;
    if (!fileIo.accessSync(current)) fileIo.mkdirSync(current);
    const rootStat = fileIo.lstatSync(current);
    if (!rootStat.isDirectory() || rootStat.isSymbolicLink()) throw new Error(localized($r('app.string.workspace_phone_workspace_is_unavailable')));
    for (let i = 0; i < parts.length; i++) {
      // listFile detects dangling symlinks too; access() alone would treat those as absent.
      if (!fileIo.listFileSync(current).includes(parts[i])) {
        if (allowMissing && i === parts.length - 1) return current + '/' + parts[i];
        throw new Error(localized($r('app.string.workspace_file_or_folder_does_not_exist_1_s'), path));
      }
      current += '/' + parts[i];
      const stat = fileIo.lstatSync(current);
      if (stat.isSymbolicLink() || (!stat.isDirectory() && !stat.isFile())) throw new Error(localized($r('app.string.workspace_symbolic_links_and_special_files_are_not_supported')));
      if (i < parts.length - 1 && !stat.isDirectory()) throw new Error(localized($r('app.string.workspace_parent_path_is_not_a_folder')));
    }
    return current;
  }
  private async digest(bytes: Uint8Array): Promise<string> {
    if (!bytes.length) return 'sha256:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';
    const md = cryptoFramework.createMd('SHA256'); await md.update({ data: bytes });
    let hex = ''; (await md.digest()).data.forEach((value: number): void => { hex += value.toString(16).padStart(2, '0'); });
    return 'sha256:' + hex;
  }
  private bytes(path: string, limit: number = LOCAL_TEXT_LIMIT): Uint8Array {
    const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
    try {
      const stat = fileIo.statSync(file.fd);
      if (!stat.isFile()) throw new Error(localized($r('app.string.workspace_select_a_regular_file')));
      if (stat.size > limit) throw new Error(localized($r('app.string.workspace_text_editing_is_limited_to_256_kib_you')));
      const bytes = new Uint8Array(stat.size + 1); let offset = 0;
      while (offset < bytes.length) {
        const chunk = new Uint8Array(bytes.length - offset);
        const count = fileIo.readSync(file.fd, chunk.buffer as ArrayBuffer);
        if (!count) break; bytes.set(chunk.subarray(0, count), offset); offset += count;
      }
      if (offset !== stat.size) throw new Error(localized($r('app.string.workspace_the_file_changed_while_being_read_try_again')));
      return bytes.slice(0, offset);
    } finally { fileIo.closeSync(file); }
  }
  private async readNow(input: string): Promise<LocalFileDocument> {
    const path = localWorkspacePath(input);
    const native = this.native(path, true);
    if (!fileIo.accessSync(native)) return { path, content: '', revision: 'missing', exists: false };
    const bytes = this.bytes(native); let content: string;
    const bom = bytes.length >= 3 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf;
    const body = bom ? bytes.slice(3) : bytes;
    // Preserve the marker explicitly; native decoder BOM behavior varies by SDK.
    try { content = (bom ? '\uFEFF' : '') + (body.length ? util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(body) : ''); }
    catch (_) { throw new Error(localized($r('app.string.workspace_this_file_is_not_utf_8_text_export'))); }
    if (content.includes('\u0000')) throw new Error(localized($r('app.string.workspace_this_file_contains_binary_content_you_can_export')));
    return { path, content, revision: await this.digest(bytes), exists: true };
  }
  nativePath(input: string): string { return this.native(localWorkspacePath(input)); }
  /** Serialize shell mutations with the same file gateway that owns native editor saves. */
  runInWorkspace<T>(operation: (directory: string) => Promise<T>): Promise<T> {
    return this.serial(async (): Promise<T> => {
      const root = this.native(LOCAL_WORKSPACE_ROOT);
      try { return await operation(root); }
      finally { this.changed(); }
    });
  }
  read(path: string): Promise<LocalFileDocument> { return this.serial((): Promise<LocalFileDocument> => this.readNow(path)); }
  documentImage(path: string, limit: number): Promise<Uint8Array | undefined> {
    return this.serial(async (): Promise<Uint8Array | undefined> => {
      const native = this.native(path);
      const stat = fileIo.lstatSync(native);
      return stat.isFile() && stat.size > 0 && stat.size <= limit ? this.bytes(native, limit) : undefined;
    });
  }
  preview(path: string, images: boolean = false): Promise<LocalFilePreview> {
    return this.serial(async (): Promise<LocalFilePreview> => {
      const native = this.native(path);
      const file = fileIo.openSync(native, fileIo.OpenMode.READ_ONLY);
      try {
        const stat = fileIo.statSync(file.fd);
        if (!stat.isFile()) throw new Error(localized($r('app.string.workspace_select_a_regular_file')));
        const mime = images ? imagePreviewMime(path) : '';
        const imageSource = mime && stat.size <= IMAGE_PREVIEW_BYTES ? fileUri.getUriFromPath(native) : undefined;
        if (mime && mime !== 'image/svg+xml') return { size: stat.size, binary: true, truncated: false, text: '', imageSource };
        const bytes = new Uint8Array(Math.min(stat.size, 65536));
        let offset = 0;
        while (offset < bytes.length) {
          const chunk = new Uint8Array(bytes.length - offset);
          const count = fileIo.readSync(file.fd, chunk.buffer as ArrayBuffer);
          if (!count) break; bytes.set(chunk.subarray(0, count), offset); offset += count;
        }
        let text = '';
        let binary = bytes.includes(0);
        if (!binary) {
          try { text = util.TextDecoder.create('utf-8', { fatal: true, ignoreBOM: true }).decodeToString(bytes.slice(0, offset), { stream: stat.size > offset }); }
          catch (_) { binary = true; }
        }
        const lines = text.split('\n');
        return { size: stat.size, binary, truncated: stat.size > offset || lines.length > 4000,
          text: lines.slice(0, 4000).join('\n'), imageSource };
      } finally { fileIo.closeSync(file); }
    });
  }
  private listNow(input: string, offset: number = 0, limit: number = 100): LocalDirectory {
    const path = localWorkspacePath(input);
    const native = this.native(path);
    if (!fileIo.lstatSync(native).isDirectory()) throw new Error(localized($r('app.string.workspace_this_path_is_not_a_folder')));
    const entries: LocalFileEntry[] = [];
    fileIo.listFileSync(native).filter((name: string): boolean => !name.startsWith('.agentgo-stage-')).forEach((name: string): void => {
      const stat = fileIo.lstatSync(native + '/' + name);
      if (!stat.isSymbolicLink() && (stat.isFile() || stat.isDirectory())) entries.push({ name, path: path + '/' + name, directory: stat.isDirectory(), size: stat.size });
    });
    entries.sort((a: LocalFileEntry, b: LocalFileEntry): number => a.directory !== b.directory ? (a.directory ? -1 : 1) : a.name.localeCompare(b.name));
    return { path, entries: entries.slice(offset, offset + limit), total: entries.length, nextOffset: offset + limit < entries.length ? offset + limit : undefined };
  }
  list(path: string = LOCAL_WORKSPACE_ROOT, offset: number = 0, limit: number = 100): Promise<LocalDirectory> {
    return this.serial(async (): Promise<LocalDirectory> => this.listNow(path, offset, limit));
  }
  private stage(parent: string): string { return parent + '/.agentgo-stage-' + util.generateRandomUUID(false); }
  private writeBytes(path: string, bytes: Uint8Array): void {
    const temp = this.stage(path.slice(0, path.lastIndexOf('/')));
    try {
      if (fileIo.accessSync(path)) fileIo.copyFileSync(path, temp);
      const file = fileIo.openSync(temp, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        let offset = 0;
        while (offset < bytes.length) {
          const count = fileIo.writeSync(file.fd, bytes.slice(offset).buffer as ArrayBuffer);
          if (count <= 0) throw new Error(localized($r('app.string.workspace_file_write_is_incomplete'))); offset += count;
        }
        fileIo.fsyncSync(file.fd);
      } finally { fileIo.closeSync(file); }
      fileIo.renameSync(temp, path);
    } finally { if (fileIo.accessSync(temp)) fileIo.unlinkSync(temp); }
  }
  private async writeNow(input: string, content: string, expectedRevision: string): Promise<LocalFileDocument> {
    const path = localWorkspacePath(input);
    const bytes = content.length ? new util.TextEncoder().encodeInto(content) : new Uint8Array(0);
    if (content.includes('\u0000') || bytes.length > LOCAL_TEXT_LIMIT) throw new Error(localized($r('app.string.workspace_only_utf_8_text_up_to_256_kib')));
    const revision = await this.digest(bytes);
    const current = await this.readNow(path);
    if (current.revision !== expectedRevision) throw new Error(localized($r('app.string.workspace_the_file_has_changed_reload_and_merge_changes')));
    this.writeBytes(this.native(path, true), bytes);
    const result: LocalFileDocument = { path, content, revision, exists: true };
    this.changed(); return result;
  }
  write(path: string, content: string, revision: string): Promise<LocalFileDocument> {
    return this.serial((): Promise<LocalFileDocument> => this.writeNow(path, content, revision));
  }
  edit(path: string, oldText: string, newText: string, revision: string): Promise<LocalFileDocument> {
    return this.serial(async (): Promise<LocalFileDocument> => {
      const current = await this.readNow(path);
      if (!current.exists) throw new Error(localized($r('app.string.workspace_file_does_not_exist')));
      if (current.revision !== revision) throw new Error(localized($r('app.string.workspace_the_file_has_changed_reload_and_merge_changes_2')));
      return this.writeNow(path, replaceLocalText(current.content, oldText, newText), revision);
    });
  }
  mkdir(input: string): Promise<string> {
    return this.serial(async (): Promise<string> => {
      const path = localWorkspacePath(input);
      const native = this.native(path, true);
      if (fileIo.accessSync(native)) throw new Error(localized($r('app.string.workspace_a_file_or_folder_with_this_name_already')));
      fileIo.mkdirSync(native); this.changed(); return path;
    });
  }
  search(input: string, query: string, content: boolean = false): Promise<LocalFileSearch> {
    return this.serial(async (): Promise<LocalFileSearch> => {
      if (!query.trim()) throw new Error(localized($r('app.string.workspace_enter_search_text')));
      const matches: LocalFileMatch[] = [];
      const queue: string[] = [localWorkspacePath(input)];
      let scanned = 0;
      let skipped = 0;
      let totalBytes = 0;
      let truncated = false;
      while (queue.length && scanned < 1000 && matches.length < 100 && totalBytes < 8 * 1024 * 1024) {
        const directory = queue.shift()!;
        const listing = this.listNow(directory, 0, 1000 - scanned);
        if (listing.nextOffset !== undefined) truncated = true;
        for (const entry of listing.entries) {
          scanned++;
          if (entry.directory) {
            if (entry.path.split('/').length < 34) queue.push(entry.path); else truncated = true;
          }
          if (!content && entry.name.toLowerCase().includes(query.toLowerCase())) matches.push({ path: entry.path, directory: entry.directory });
          if (content && !entry.directory) {
            if (entry.size > LOCAL_TEXT_LIMIT) { skipped++; continue; }
            totalBytes += entry.size;
            if (totalBytes > 8 * 1024 * 1024) { truncated = true; break; }
            try {
              const doc = await this.readNow(entry.path);
              const lines = doc.content.split('\n');
              for (let i = 0; i < lines.length && matches.length < 100; i++) {
                const index = lines[i].toLowerCase().indexOf(query.toLowerCase());
                if (index >= 0) matches.push({ path: entry.path, line: i + 1, text: lines[i].slice(Math.max(0, index - 80), index + 240) });
              }
            } catch (_) { skipped++; }
          }
          if (matches.length >= 100) { truncated = true; break; }
        }
      }
      return { matches, truncated: truncated || queue.length > 0, skipped, scanned };
    });
  }
  async importFiles(directory: string): Promise<string[]> {
    const path = localWorkspacePath(directory);
    const uris = await new picker.DocumentViewPicker(this.context).select({ maxSelectNumber: 10 });
    return this.serial(async (): Promise<string[]> => {
      const imported: string[] = []; const parent = this.native(path);
      for (const uri of uris) {
        const name = new fileUri.FileUri(uri).name;
        let destination = localChild(path, name);
        let suffix = 1;
        while (fileIo.listFileSync(parent).includes(destination.slice(destination.lastIndexOf('/') + 1))) destination = localChild(path, '(' + suffix++ + ') ' + name);
        const source = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
        const temp = this.stage(parent);
        try {
          const stat = fileIo.statSync(source.fd);
          if (!stat.isFile() || stat.size > LOCAL_IMPORT_LIMIT) throw new Error(localized($r('app.string.workspace_1_s_only_regular_files_up_to_50'), name));
          await fileIo.copyFile(source.fd, temp);
          if (fileIo.statSync(temp).size !== stat.size) throw new Error(localized($r('app.string.workspace_1_s_import_incomplete'), name));
          fileIo.renameSync(temp, this.native(destination, true)); imported.push(destination); this.changed();
        } catch (error) { throw new Error(localized($r('app.string.workspace_files_imported_1_d_2_s'), imported.length, (error as Error).message)); }
        finally { fileIo.closeSync(source); if (fileIo.accessSync(temp)) fileIo.unlinkSync(temp); }
      }
      return imported;
    });
  }
  async importFile(sourcePath: string, directory: string = '/workspace/attachments', name?: string): Promise<string> {
    const path = localWorkspacePath(directory);
    return this.serial(async (): Promise<string> => {
      const parent = this.native(path, true);
      if (!fileIo.accessSync(parent)) fileIo.mkdirSync(parent);
      const parentStat = fileIo.lstatSync(parent);
      if (!parentStat.isDirectory() || parentStat.isSymbolicLink()) throw new Error(localized($r('app.string.workspace_this_path_is_not_a_folder')));
      const base = (name || sourcePath.slice(sourcePath.lastIndexOf('/') + 1)).replace(/[\x00-\x1f/\\]/g, '_').slice(0, 180) || 'attachment';
      let destination = localChild(path, base);
      let suffix = 1;
      while (fileIo.listFileSync(parent).includes(destination.slice(destination.lastIndexOf('/') + 1))) destination = localChild(path, '(' + suffix++ + ') ' + base);
      const source = fileIo.openSync(sourcePath, fileIo.OpenMode.READ_ONLY);
      const temp = this.stage(parent);
      try {
        const stat = fileIo.statSync(source.fd);
        if (!stat.isFile() || stat.size > LOCAL_IMPORT_LIMIT) throw new Error(localized($r('app.string.workspace_1_s_only_regular_files_up_to_50'), base));
        await fileIo.copyFile(source.fd, temp);
        if (fileIo.statSync(temp).size !== stat.size) throw new Error(localized($r('app.string.workspace_1_s_import_incomplete'), base));
        fileIo.renameSync(temp, this.native(destination, true)); this.changed(); return destination;
      } finally { fileIo.closeSync(source); if (fileIo.accessSync(temp)) fileIo.unlinkSync(temp); }
    });
  }
  async exportFile(input: string): Promise<boolean> {
    const path = localWorkspacePath(input);
    const uris = await new picker.DocumentViewPicker(this.context).save({ newFileNames: [path.slice(path.lastIndexOf('/') + 1)] });
    if (!uris.length) return false;
    return this.serial(async (): Promise<boolean> => {
      const source = fileIo.openSync(this.native(path), fileIo.OpenMode.READ_ONLY);
      let output: fileIo.File | undefined;
      try {
        const stat = fileIo.statSync(source.fd);
        if (!stat.isFile()) throw new Error(localized($r('app.string.workspace_only_files_can_be_exported')));
        output = fileIo.openSync(uris[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
        await fileIo.copyFile(source.fd, output.fd);
        if (fileIo.statSync(output.fd).size !== stat.size) throw new Error(localized($r('app.string.workspace_export_incomplete')));
        fileIo.fsyncSync(output.fd);
        const saved = output; output = undefined; fileIo.closeSync(saved); return true;
      } catch (_) { throw new Error(localized($r('app.string.workspace_export_did_not_finish_try_again_the_destination'))); }
      finally { try { if (output) fileIo.closeSync(output); } finally { fileIo.closeSync(source); } }
    });
  }
  async execute(name: string, args: AppToolArgs): Promise<string> {
    if (name === 'list_directory') return JSON.stringify(await this.list(args.path, args.offset, args.limit));
    if (name === 'read_file') return JSON.stringify(await this.read(args.path!));
    if (name === 'write_file') { const doc = await this.write(args.path!, args.content!, args.expectedRevision!); return JSON.stringify({ path: doc.path, revision: doc.revision, saved: true }); }
    if (name === 'edit_file') { const doc = await this.edit(args.path!, args.oldText!, args.newText!, args.expectedRevision!); return JSON.stringify({ path: doc.path, revision: doc.revision, saved: true }); }
    if (name === 'create_directory') return JSON.stringify({ path: await this.mkdir(args.path!), created: true });
    if (name === 'search_files') return JSON.stringify(await this.search(args.path ?? LOCAL_WORKSPACE_ROOT, args.query!, args.searchContent));
    throw new Error(localized($r('app.string.workspace_unknown_phone_file_tool')));
  }
}
