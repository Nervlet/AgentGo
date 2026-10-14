import { localized } from '../../shared/i18n/Localization';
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
      if (written <= 0) throw new Error(localized($r('app.string.app_could_not_finish_saving_check_available_storage_and_try_140')));
      offset += written;
    }
    fileIo.fsyncSync(file.fd);
  } finally { fileIo.closeSync(file); }
  fileIo.renameSync(path + '.tmp', path);
}

export function readSettingsFile(path: string, maxBytes: number): string | undefined {
  if (!fileIo.accessSync(path)) return undefined;
  if (fileIo.statSync(path).size > maxBytes) throw new Error(localized($r('app.string.app_the_configuration_file_is_too_large_the_original_file_141')));
  return fileIo.readTextSync(path);
}
