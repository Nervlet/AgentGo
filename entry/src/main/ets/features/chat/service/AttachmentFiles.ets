import { localized } from '../../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { TaskAttachment, MAX_ATTACHMENT_SIZE, MAX_ATTACHMENTS, MAX_IMAGE_SIZE, attachmentImageMimeType } from '../../../core/workspace/TaskAttachment';
import { SshCommandSession } from '../../../core/ssh/SshCommandSession';
import { SshExecChannel } from '../../../core/ssh/SshExecChannel';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { nativeSshDataTransport } from '../../../core/ssh/SshCore';
import { KnownHostsStore } from '../../../core/ssh/KnownHostsStore';
import { CredentialRuntime } from '../../../core/credentials/CredentialRuntime';
import { transferAttachment } from './AttachmentTransfer';

export class AttachmentFiles {
  private context: common.UIAbilityContext;
  constructor(context: common.UIAbilityContext) { this.context = context; }

  private path(id: string): string {
    if (!/^[a-f0-9-]{36}$/.test(id)) throw new Error(localized($r('app.string.chat_invalid_attachment_id')));
    return this.context.filesDir + '/chat-attachments/' + id;
  }
  cachedPath(id: string): string { return this.path(id); }

  async select(remaining: number): Promise<string[]> {
    if (remaining <= 0) throw new Error(localized($r('app.string.chat_you_can_attach_up_to_10_files_per_message')));
    return new picker.DocumentViewPicker(this.context).select({ maxSelectNumber: Math.min(remaining, MAX_ATTACHMENTS) });
  }

  async selectImages(remaining: number): Promise<string[]> {
    if (remaining <= 0) throw new Error(localized($r('app.string.chat_you_can_attach_up_to_10_files_per_message')));
    const result = await new photoAccessHelper.PhotoViewPicker().select({
      MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE, maxSelectNumber: Math.min(remaining, MAX_ATTACHMENTS) });
    return result.photoUris;
  }

  async prepare(uri: string, target: string, imageOnly: boolean = false): Promise<TaskAttachment> {
    const id = util.generateRandomUUID();
    const name = new fileUri.FileUri(uri).name.replace(/[\x00-\x1f/\\]/g, '_').slice(0, 180) || localized($r('app.string.chat_attachment'));
    const source = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    try { return await this.copySource(source, id, name, target, imageOnly); }
    finally { await fileIo.close(source); }
  }

  /** Import a native file (for example /workspace/attachments/x.png) with the same binary checks. */
  async prepareLocal(sourcePath: string, target: string, name?: string, imageOnly: boolean = false): Promise<TaskAttachment> {
    const id = util.generateRandomUUID();
    const sourceName = (name || sourcePath.slice(sourcePath.lastIndexOf('/') + 1)).replace(/[\x00-\x1f/\\]/g, '_').slice(0, 180) || localized($r('app.string.chat_attachment'));
    const source = await fileIo.open(sourcePath, fileIo.OpenMode.READ_ONLY);
    try { return await this.copySource(source, id, sourceName, target, imageOnly); }
    finally { await fileIo.close(source); }
  }

  private async copySource(source: fileIo.File, id: string, name: string, target: string, imageOnly: boolean): Promise<TaskAttachment> {
    try {
      const stat = await fileIo.stat(source.fd);
      if (!stat.isFile()) throw new Error(localized($r('app.string.chat_choose_a_file')));
      if (stat.size > MAX_ATTACHMENT_SIZE) throw new Error(localized($r('app.string.chat_file_too_large'), name));
      const directory = this.context.filesDir + '/chat-attachments';
      if (!(await fileIo.access(directory))) await fileIo.mkdir(directory);
      await fileIo.copyFile(source.fd, this.path(id));
      if ((await fileIo.stat(this.path(id))).size !== stat.size) throw new Error(localized($r('app.string.chat_file_copy_is_incomplete_add_it_again')));
      const header = new Uint8Array(Math.min(stat.size, 32));
      const copied = await fileIo.open(this.path(id), fileIo.OpenMode.READ_ONLY);
      let headerSize = 0;
      try { headerSize = header.length ? await fileIo.read(copied.fd, header.buffer, { offset: 0, length: header.length }) : 0; }
      finally { await fileIo.close(copied); }
      const mimeType = attachmentImageMimeType(header.slice(0, headerSize));
      if (imageOnly && !mimeType) throw new Error(localized($r('app.string.chat_this_image_format_is_unsupported_export_it_as_png_jpeg_webp_or_gi')));
      if (mimeType && stat.size > MAX_IMAGE_SIZE) throw new Error(localized($r('app.string.chat_image_too_large'), name));
      return { id, name, size: stat.size, status: 'uploading', transferred: 0, remotePath: '', target, error: '',
        mimeType: mimeType || undefined, localPath: mimeType ? this.path(id) : undefined };
    } catch (error) { await this.remove(id); throw error as Error; }
  }

  connection(host: HostProfile): SshCommandSession {
    CredentialRuntime.configure(this.context);
    return new SshCommandSession(host, (state: (value: SshConnectionState) => void, data: (value: string) => void): SshExecChannel =>
      new SshExecChannel(nativeSshDataTransport(), new KnownHostsStore(this.context), CredentialRuntime.connections(), state, data));
  }

  async upload(connection: SshCommandSession, file: TaskAttachment, progress: (bytes: number) => void,
    cancelled: () => boolean): Promise<string> {
    let source: fileIo.File;
    try { source = await fileIo.open(this.path(file.id), fileIo.OpenMode.READ_ONLY); }
    catch (_) { throw new Error(localized($r('app.string.chat_local_attachment_is_unavailable_remove_it_and_add_it_again'))); }
    try {
      if ((await fileIo.stat(source.fd)).size !== file.size) throw new Error(localized($r('app.string.chat_local_attachment_has_changed_add_it_again')));
      return await transferAttachment(connection, file, async (offset: number, length: number): Promise<Uint8Array> => {
        const bytes = new Uint8Array(length);
        const count = await fileIo.read(source.fd, bytes.buffer, { offset, length });
        return bytes.slice(0, count);
      }, progress, cancelled);
    } finally { await fileIo.close(source); }
  }

  async remove(id: string): Promise<void> {
    try { await fileIo.unlink(this.path(id)); } catch (_) {}
  }
}
