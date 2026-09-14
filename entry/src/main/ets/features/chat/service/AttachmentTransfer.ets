import { util } from '@kit.ArkTS';
import { SshCommandRunner } from '../../../core/ssh/SshCommandSession';
import { TaskAttachment, MAX_ATTACHMENT_SIZE } from '../../../core/workspace/TaskAttachment';
import { shellQuote } from '../../workspace/service/RemoteWorkspaceService';

export type AttachmentReader = (offset: number, length: number) => Promise<Uint8Array>;

/** Bounded binary chunks over a dedicated SSH shell; never writes into the user's project. */
export async function transferAttachment(runner: SshCommandRunner, file: TaskAttachment, read: AttachmentReader,
  progress: (bytes: number) => void, cancelled: () => boolean): Promise<string> {
  if (!Number.isSafeInteger(file.size) || file.size < 0 || file.size > MAX_ATTACHMENT_SIZE) throw new Error('单个文件不能超过 50 MB');
  if (!file.name || /[\x00-\x1f/\\]/.test(file.name) || file.name === '.' || file.name === '..') throw new Error('文件名无效');
  const assertActive = (): void => { if (cancelled()) throw new Error('上传已取消'); };
  const execute = async (command: string): Promise<string> => {
    assertActive();
    const result = await runner.run(command);
    if (result.exitCode !== 0) throw new Error('远端文件写入失败，请检查磁盘空间和目录权限后重试');
    return result.stdout;
  };
  let directory = ''; let complete = false;
  try {
    directory = (await execute('umask 077; base="$HOME/.nervlet-attachments"; test ! -L "$base" || exit 1; ' +
      'mkdir -p "$base" && chmod 700 "$base" && mktemp -d "$base/upload.XXXXXXXXXX"')).trim();
    if (!/^\/[^\x00-\x1f]*\/\.nervlet-attachments\/upload\.[a-zA-Z0-9]+$/.test(directory)) {
      directory = ''; throw new Error('无法确认远端上传目录');
    }
    const partial = shellQuote(directory + '/.partial');
    const destination = directory + '/' + (file.name === '.partial' ? 'attachment.partial' : file.name);
    await execute('umask 077; : > ' + partial);
    const base64 = new util.Base64Helper();
    let offset = 0;
    while (offset < file.size) {
      assertActive();
      const bytes = await read(offset, Math.min(192 * 1024, file.size - offset));
      if (!bytes.length || bytes.length > Math.min(192 * 1024, file.size - offset)) throw new Error('本地文件读取不完整，请重新添加');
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
