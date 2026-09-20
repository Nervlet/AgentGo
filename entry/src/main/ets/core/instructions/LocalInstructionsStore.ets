import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { writeSettingsFile } from '../../features/settings/service/SettingsFile';
import { MachineInstructionsDocument, MachineInstructionsError, MAX_MACHINE_INSTRUCTIONS_BYTES,
  instructionsContentBytes, validateInstructionsRevision } from './MachineInstructionsModels';

/** App-private machine instructions, shared by all global conversations. */
export class LocalInstructionsStore {
  private path: string;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/AGENTS.md'; }
  private async revision(content: string): Promise<string> {
    const digest = cryptoFramework.createMd('SHA256');
    await digest.update({ data: new util.TextEncoder().encodeInto(content) });
    const bytes = (await digest.digest()).data;
    let hex = ''; bytes.forEach((value: number): void => { hex += value.toString(16).padStart(2, '0'); });
    return 'sha256:' + hex;
  }
  async read(): Promise<MachineInstructionsDocument> {
    if (!fileIo.accessSync(this.path)) return { path: this.path, content: '', revision: 'missing', exists: false };
    const file = fileIo.openSync(this.path, fileIo.OpenMode.READ_ONLY);
    let content: string;
    try {
      const stat = fileIo.statSync(file.fd);
      if (!stat.isFile()) throw new MachineInstructionsError('NOT_A_FILE', '本机 AGENTS.md 不是普通文件');
      if (stat.size > MAX_MACHINE_INSTRUCTIONS_BYTES) throw new MachineInstructionsError('TOO_LARGE', 'AGENTS.md 不能超过 128 KiB');
      const bytes = new Uint8Array(stat.size + 1);
      const count = fileIo.readSync(file.fd, bytes.buffer);
      if (count !== stat.size) throw new MachineInstructionsError('READ_CHANGED', '文件在读取期间发生变化，请重新读取');
      try { content = new util.TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decodeToString(bytes.subarray(0, count)); }
      catch (_) { throw new MachineInstructionsError('INVALID_CONTENT', 'AGENTS.md 不是有效的 UTF-8 文本'); }
      instructionsContentBytes(content);
    } finally { fileIo.closeSync(file); }
    return { path: this.path, content, revision: await this.revision(content), exists: true };
  }
  async write(content: string, expectedRevision: string): Promise<MachineInstructionsDocument> {
    instructionsContentBytes(content); validateInstructionsRevision(expectedRevision);
    const revision = await this.revision(content);
    const current = await this.read();
    if (current.revision !== expectedRevision) throw new MachineInstructionsError('CONFLICT', 'AGENTS.md 已在其他位置修改，请重新读取后合并；当前草稿已保留');
    writeSettingsFile(this.path, content);
    return { path: this.path, content, revision, exists: true };
  }
}
