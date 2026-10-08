import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

/** Metadata or ciphertext only. The destination stays intact until the entire new file is durable. */
export function writeSettingsFile(path: string, text: string): void {
  const bytes = new util.TextEncoder().encodeInto(text);
  const file = fileIo.openSync(path + '.tmp', fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
  try {
    let offset = 0;
    while (offset < bytes.length) {
      const written = fileIo.writeSync(file.fd, bytes.slice(offset).buffer);
      if (written <= 0) throw new Error('保存未完成，请检查可用存储空间后重试');
      offset += written;
    }
    fileIo.fsyncSync(file.fd);
  } finally { fileIo.closeSync(file); }
  fileIo.renameSync(path + '.tmp', path);
}

export function readSettingsFile(path: string, maxBytes: number): string | undefined {
  if (!fileIo.accessSync(path)) return undefined;
  if (fileIo.statSync(path).size > maxBytes) throw new Error('配置文件过大，原文件已保留');
  return fileIo.readTextSync(path);
}
