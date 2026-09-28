import { common } from '@kit.AbilityKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { DownloadFile, DownloadFiles } from './RemoteFileDownload';

async function writeAll(fd: number, bytes: Uint8Array): Promise<void> {
  let offset = 0;
  while (offset < bytes.length) {
    const chunk = bytes.slice(offset);
    const count = await fileIo.write(fd, chunk.buffer as ArrayBuffer);
    if (!Number.isInteger(count) || count <= 0 || count > chunk.length) throw new Error('本地文件写入不完整');
    offset += count;
  }
}
class DeviceDownloadFile implements DownloadFile {
  private context: common.UIAbilityContext;
  private directory: string;
  private writer?: fileIo.File;
  private size: number = -1;
  constructor(context: common.UIAbilityContext, directory: string, writer: fileIo.File) {
    this.context = context; this.directory = directory; this.writer = writer;
  }
  async write(bytes: Uint8Array): Promise<void> {
    if (!this.writer || this.size >= 0) throw new Error('下载临时文件已关闭');
    await writeAll(this.writer.fd, bytes);
  }
  async finish(): Promise<number> {
    if (!this.writer) throw new Error('下载临时文件已关闭');
    await fileIo.fsync(this.writer.fd);
    this.size = (await fileIo.stat(this.writer.fd)).size;
    await fileIo.close(this.writer); this.writer = undefined;
    return this.size;
  }
  async save(name: string, cancelled: () => boolean, copying: () => void): Promise<boolean> {
    if (this.size < 0 || cancelled()) return false;
    const uris = await new picker.DocumentViewPicker(this.context).save({ newFileNames: [name] });
    if (!uris.length || cancelled()) return false;
    // No remote bytes touch the selected destination until the complete staged file is verified.
    copying();
    let source: fileIo.File | undefined, destination: fileIo.File | undefined;
    try {
      source = await fileIo.open(this.directory + '/content', fileIo.OpenMode.READ_ONLY);
      if (cancelled()) return false;
      destination = await fileIo.open(uris[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      let copied = 0;
      const bytes = new Uint8Array(65536);
      while (true) {
        if (cancelled()) throw new Error('保存已取消');
        const count = await fileIo.read(source.fd, bytes.buffer as ArrayBuffer);
        if (!count) break;
        await writeAll(destination.fd, bytes.slice(0, count)); copied += count;
      }
      if (copied !== this.size || (await fileIo.stat(destination.fd)).size !== this.size) throw new Error('保存不完整');
      await fileIo.fsync(destination.fd);
      // A close failure must not report a successful export.
      const output = destination; destination = undefined; await fileIo.close(output);
      return true;
    } catch (_) { throw new Error('保存未完成，请检查空间和权限；目标位置可能保留不完整文件'); }
    finally { try { if (destination) await fileIo.close(destination); } finally { if (source) await fileIo.close(source); } }
  }
  async dispose(): Promise<void> {
    try { if (this.writer) await fileIo.close(this.writer); }
    finally {
      this.writer = undefined;
      try { await fileIo.unlink(this.directory + '/content'); }
      finally { await fileIo.rmdir(this.directory); }
    }
  }
}
export class DeviceDownloadFiles implements DownloadFiles {
  private context: common.UIAbilityContext;
  private static cleaned: Set<string> = new Set<string>();
  constructor(context: common.UIAbilityContext) {
    this.context = context;
    // Recover only this feature's private leftovers after a process kill, once per process.
    if (!DeviceDownloadFiles.cleaned.has(context.cacheDir)) {
      DeviceDownloadFiles.cleaned.add(context.cacheDir);
      try {
        fileIo.listFileSync(context.cacheDir).filter((name: string): boolean => /^remote-download-[a-zA-Z0-9]{6}$/.test(name))
          .forEach((name: string): void => {
            const directory = context.cacheDir + '/' + name;
            try {
              if (!fileIo.lstatSync(directory).isDirectory()) return;
              fileIo.unlinkSync(directory + '/content'); fileIo.rmdirSync(directory);
            } catch (_) {}
          });
      } catch (_) {}
    }
  }
  async create(): Promise<DownloadFile> {
    const directory = await fileIo.mkdtemp(this.context.cacheDir + '/remote-download-XXXXXX');
    try {
      const writer = await fileIo.open(directory + '/content', fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE);
      return new DeviceDownloadFile(this.context, directory, writer);
    } catch (_) { await fileIo.rmdir(directory); throw new Error('无法创建下载临时文件，请检查手机剩余空间'); }
  }
}
