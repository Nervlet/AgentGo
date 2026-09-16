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
    if (!/^[a-f0-9-]{36}$/.test(id)) throw new Error('附件标识无效');
    return this.context.filesDir + '/chat-attachments/' + id;
  }

  async select(remaining: number): Promise<string[]> {
    if (remaining <= 0) throw new Error('每条消息最多添加 10 个文件');
    return new picker.DocumentViewPicker(this.context).select({ maxSelectNumber: Math.min(remaining, MAX_ATTACHMENTS) });
  }

  async selectImages(remaining: number): Promise<string[]> {
    if (remaining <= 0) throw new Error('每条消息最多添加 10 个文件');
    const result = await new photoAccessHelper.PhotoViewPicker().select({
      MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE, maxSelectNumber: Math.min(remaining, MAX_ATTACHMENTS) });
    return result.photoUris;
  }

  async prepare(uri: string, target: string, imageOnly: boolean = false): Promise<TaskAttachment> {
    const id = util.generateRandomUUID();
    const name = new fileUri.FileUri(uri).name.replace(/[\x00-\x1f/\\]/g, '_').slice(0, 180) || '附件';
    const source = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY);
    try {
      const stat = await fileIo.stat(source.fd);
      if (!stat.isFile()) throw new Error('请选择文件');
      if (stat.size > MAX_ATTACHMENT_SIZE) throw new Error(name + ' 超过 50 MB，请选择较小的文件');
      const directory = this.context.filesDir + '/chat-attachments';
      if (!(await fileIo.access(directory))) await fileIo.mkdir(directory);
      await fileIo.copyFile(source.fd, this.path(id));
      if ((await fileIo.stat(this.path(id))).size !== stat.size) throw new Error('文件复制不完整，请重新添加');
      const header = new Uint8Array(Math.min(stat.size, 32));
      const copied = await fileIo.open(this.path(id), fileIo.OpenMode.READ_ONLY);
      let headerSize = 0;
      try { headerSize = header.length ? await fileIo.read(copied.fd, header.buffer, { offset: 0, length: header.length }) : 0; }
      finally { await fileIo.close(copied); }
      const mimeType = attachmentImageMimeType(header.slice(0, headerSize));
      if (imageOnly && !mimeType) throw new Error('这张图片暂不支持识别，请导出为 PNG、JPEG、WebP 或 GIF 后添加（暂不支持 HEIC）');
      if (mimeType && stat.size > MAX_IMAGE_SIZE) throw new Error(name + ' 超过 20 MB，请缩小图片后重新添加');
      return { id, name, size: stat.size, status: 'uploading', transferred: 0, remotePath: '', target, error: '',
        mimeType: mimeType || undefined, localPath: mimeType ? this.path(id) : undefined };
    } catch (error) { await this.remove(id); throw error as Error; }
    finally { await fileIo.close(source); }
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
    catch (_) { throw new Error('本地附件已不可用，请移除后重新添加'); }
    try {
      if ((await fileIo.stat(source.fd)).size !== file.size) throw new Error('本地附件已发生变化，请重新添加');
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
