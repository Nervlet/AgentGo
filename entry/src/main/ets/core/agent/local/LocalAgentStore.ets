import { localized } from '../../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { LocalAgentRecord, LocalToolReceipt } from './LocalAgentProtocol';

/** Native delivery/operation ledger. Conversation content and selection live only in Pi Durable. */
export class LocalAgentStore {
  private directory: string;
  constructor(context: common.UIAbilityContext) {
    this.directory = context.filesDir + '/global-agent';
    if (!fileIo.accessSync(this.directory)) fileIo.mkdirSync(this.directory);
  }
  private path(id: string): string {
    if (!/^global-[a-zA-Z0-9_-]{1,100}$/.test(id)) throw new Error(localized($r('app.string.agent_invalid_global_session_id_417')));
    return this.directory + '/' + id + '.json';
  }
  load(id: string): LocalAgentRecord | undefined {
    const path = this.path(id);
    if (!fileIo.accessSync(path)) return undefined;
    if (fileIo.statSync(path).size > 24 * 1024 * 1024) throw new Error(localized($r('app.string.agent_global_session_records_are_too_large_the_original_file_418')));
    const record = JSON.parse(fileIo.readTextSync(path)) as LocalAgentRecord;
    if (!record || record.taskId !== id ||
      (record.abortPending !== undefined && typeof record.abortPending !== 'boolean') ||
      (record.durableReady !== undefined && typeof record.durableReady !== 'boolean') ||
      !Array.isArray(record.receipts) || !record.receipts.every((r: LocalToolReceipt) =>
        !!r && typeof r.id === 'string' && !!r.id && ['started', 'completed'].includes(r.state) &&
        (r.result === undefined || typeof r.result === 'string') && (r.error===undefined||typeof r.error==='boolean')) ||
      (record.resume!==undefined&&(!record.resume||typeof record.resume.originRunId!=='string'||typeof record.resume.prompt!=='string'||record.resume.prompt.length>128000||typeof record.resume.paused!=='boolean'||
        (record.resume.replaceEntryId!==undefined&&(typeof record.resume.replaceEntryId!=='string'||!record.resume.replaceEntryId||record.resume.replaceEntryId.length>160))||
        (record.resume.recovery!==undefined&&(!['continue','retry'].includes(record.resume.recovery)||typeof record.resume.recoveryRevision!=='string'||!record.resume.recoveryRevision))||
        (record.resume.preserveDraft!==undefined&&typeof record.resume.preserveDraft!=='boolean'))) ||
      new Set(record.receipts.map((r: LocalToolReceipt) => r.id)).size !== record.receipts.length)
      throw new Error(localized($r('app.string.agent_could_not_read_global_session_records_the_original_file_419')));
    return { taskId: record.taskId, receipts: record.receipts.map((r: LocalToolReceipt): LocalToolReceipt => ({ id: r.id, state: r.state, result: r.result, error: r.error })), resume: record.resume,
      abortPending: record.abortPending, durableReady: record.durableReady };
  }
  save(record: LocalAgentRecord): void {
    const path = this.path(record.taskId); const bytes = new util.TextEncoder().encodeInto(JSON.stringify(record));
    if (bytes.length > 24 * 1024 * 1024) throw new Error(localized($r('app.string.agent_global_session_context_is_too_large_create_a_new_420')));
    const file = fileIo.openSync(path + '.tmp', fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      let offset = 0;
      while (offset < bytes.length) {
        const count = fileIo.writeSync(file.fd, bytes.slice(offset).buffer);
        if (count <= 0) throw new Error(localized($r('app.string.agent_global_session_records_were_not_saved_421')));
        offset += count;
      }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(path + '.tmp', path);
  }
  remove(id: string): void { const path = this.path(id); if (fileIo.accessSync(path)) fileIo.unlinkSync(path); if (fileIo.accessSync(path + '.tmp')) fileIo.unlinkSync(path + '.tmp'); }
}
