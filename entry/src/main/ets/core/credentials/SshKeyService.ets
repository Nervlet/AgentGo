import sshCore, { SshKeyMaterial } from 'libssh_core.so';
import { common } from '@kit.AbilityKit';
import { picker, fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

export class SshKeyService {
  static generate(): Promise<SshKeyMaterial> { return sshCore.generateKey(); }
  static inspect(text: string, passphrase: string): Promise<SshKeyMaterial> {
    return sshCore.inspectKey(text, passphrase);
  }
  static async chooseFile(context: common.UIAbilityContext): Promise<string> {
    const paths = await new picker.DocumentViewPicker(context).select({ maxSelectNumber: 1 });
    if (!paths.length) return '';
    const file = await fileIo.open(paths[0], fileIo.OpenMode.READ_ONLY);
    let bytes: Uint8Array = new Uint8Array();
    try {
      const size = (await fileIo.stat(file.fd)).size;
      if (size <= 0 || size > 65536) throw new Error('请选择不超过 64 KB 的私钥文件');
      bytes = new Uint8Array(size);
      const count = await fileIo.read(file.fd, bytes.buffer);
      if (count !== size) throw new Error('私钥文件未能完整读取');
      return new util.TextDecoder('utf-8', { fatal: true }).decodeToString(bytes);
    } finally { bytes.fill(0); await fileIo.close(file); }
  }
}
