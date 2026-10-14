import { localized } from '../../../shared/i18n/Localization';
import { util } from '@kit.ArkTS';
import { SshCommandRunner } from '../../../core/ssh/SshCommandSession';
import { TaskAttachment, MAX_ATTACHMENT_SIZE } from '../../../core/workspace/TaskAttachment';
import { shellQuote } from '../../workspace/service/WorkspaceService';

export type AttachmentReader = (offset: number, length: number) => Promise<Uint8Array>;

/** Bounded binary chunks over a dedicated SSH shell; never writes into the user's project. */
export async function transferAttachment(runner: SshCommandRunner, file: TaskAttachment, read: AttachmentReader,
  progress: (bytes: number) => void, cancelled: () => boolean): Promise<string> {
  if (!Number.isSafeInteger(file.size) || file.size < 0 || file.size > MAX_ATTACHMENT_SIZE) throw new Error(localized($r('app.string.chat_each_file_must_be_50_mb_or_smaller')));
  if (!file.name || /[\x00-\x1f/\\]/.test(file.name) || file.name === '.' || file.name === '..') throw new Error(localized($r('app.string.chat_invalid_file_name')));
  const assertActive = (): void => { if (cancelled()) throw new Error(localized($r('app.string.chat_upload_cancelled'))); };
  const execute = async (command: string): Promise<string> => {
    assertActive();
    const result = await runner.run(command);
    if (result.exitCode !== 0) throw new Error(localized($r('app.string.chat_could_not_write_the_remote_file_check_disk_space_and_directory_pe')));
    return result.stdout;
  };
  let directory = ''; let complete = false;
  try {
    directory = (await execute('umask 077; base="$HOME/.nervlet-attachments"; test ! -L "$base" || exit 1; ' +
      'mkdir -p "$base" && chmod 700 "$base" && mktemp -d "$base/upload.XXXXXXXXXX"')).trim();
    if (!/^\/[^\x00-\x1f]*\/\.nervlet-attachments\/upload\.[a-zA-Z0-9]+$/.test(directory)) {
      directory = ''; throw new Error(localized($r('app.string.chat_could_not_verify_the_remote_upload_directory')));
    }
    const partial = shellQuote(directory + '/.partial');
    const destination = directory + '/' + (file.name === '.partial' ? 'attachment.partial' : file.name);
    await execute('umask 077; : > ' + partial);
    const base64 = new util.Base64Helper();
    let offset = 0;
    while (offset < file.size) {
      assertActive();
      const bytes = await read(offset, Math.min(192 * 1024, file.size - offset));
      if (!bytes.length || bytes.length > Math.min(192 * 1024, file.size - offset)) throw new Error(localized($r('app.string.chat_could_not_read_the_entire_local_file_add_it_again')));
      assertActive();
      await execute('test "$(wc -c < ' + partial + ')" -eq ' + offset + ' && printf %s ' +
        shellQuote(base64.encodeToStringSync(bytes)) + ' | base64 -d >> ' + partial);
      offset += bytes.length; progress(offset);
    }
    await execute('test "$(wc -c < ' + partial + ')" -eq ' + file.size + ' && mv ' + partial + ' ' + shellQuote(destination));
    assertActive(); complete = true; progress(file.size);
    return destination;
  } finally {
    // Only our unique staging directory can be removed. Do not reconnect after cancellation.
    if (directory && !complete && !cancelled()) {
      try { await runner.run('rm -f ' + shellQuote(directory + '/.partial') + '; rmdir ' + shellQuote(directory)); } catch (_) {}
    }
  }
}
