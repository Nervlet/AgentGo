import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { writeSettingsFile } from '../storage/SettingsFile';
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
      if (!stat.isFile()) throw new MachineInstructionsError('NOT_A_FILE', localized($r('app.string.settings_core_local_agents_md_is_not_a_regular_file_138')));
      if (stat.size > MAX_MACHINE_INSTRUCTIONS_BYTES) throw new MachineInstructionsError('TOO_LARGE', localized($r('app.string.settings_core_agents_md_must_not_exceed_128_kib_139')));
      const bytes = new Uint8Array(stat.size + 1);
      const count = fileIo.readSync(file.fd, bytes.buffer);
      if (count !== stat.size) throw new MachineInstructionsError('READ_CHANGED', localized($r('app.string.settings_core_file_changed_while_reading_reload_it_140')));
      try { content = new util.TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decodeToString(bytes.subarray(0, count)); }
      catch (_) { throw new MachineInstructionsError('INVALID_CONTENT', localized($r('app.string.settings_core_agents_md_is_not_valid_utf_8_text_141'))); }
      instructionsContentBytes(content);
    } finally { fileIo.closeSync(file); }
    return { path: this.path, content, revision: await this.revision(content), exists: true };
  }
  async write(content: string, expectedRevision: string): Promise<MachineInstructionsDocument> {
    instructionsContentBytes(content); validateInstructionsRevision(expectedRevision);
    const revision = await this.revision(content);
    const current = await this.read();
    if (current.revision !== expectedRevision) throw new MachineInstructionsError('CONFLICT', localized($r('app.string.settings_core_agents_md_was_edited_elsewhere_reload_and_merge_your_draft_i_142')));
    writeSettingsFile(this.path, content);
    return { path: this.path, content, revision, exists: true };
  }
}
