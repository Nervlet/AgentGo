import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo } from '@kit.CoreFileKit';
import { LocalAgentRecord, LocalToolReceipt } from './LocalAgentProtocol';
import { validAgentMessage } from '../AgentState';

/** Atomic UI projection and native operation ledger; execution state lives in Durable SQLite. */
export class LocalAgentStore {
  private directory: string;
  constructor(context: common.UIAbilityContext) {
    this.directory = context.filesDir + '/global-agent';
    if (!fileIo.accessSync(this.directory)) fileIo.mkdirSync(this.directory);
  }
  private path(id: string): string {
    if (!/^global-[a-zA-Z0-9_-]{1,100}$/.test(id)) throw new Error('全局会话标识无效');
    return this.directory + '/' + id + '.json';
  }
  load(id: string): LocalAgentRecord | undefined {
    const path = this.path(id);
    if (!fileIo.accessSync(path)) return undefined;
    if (fileIo.statSync(path).size > 24 * 1024 * 1024) throw new Error('全局会话记录过大，原文件已保留');
    const record = JSON.parse(fileIo.readTextSync(path)) as LocalAgentRecord;
    if (record?.version !== 3) throw new Error('此会话属于旧版手机引擎，原记录已保留，请新建全局会话');
    if (!record || record.taskId !== id || typeof record.context !== 'string' ||
      !Array.isArray(JSON.parse(record.context)) || !record.snapshot || record.snapshot.sessionId !== id ||
      record.snapshot.projectId !== '' || record.snapshot.cwd !== '' || !Array.isArray(record.snapshot.messages) ||
      !record.snapshot.messages.every(validAgentMessage) || !['idle', 'running', 'failed', 'interrupted'].includes(record.snapshot.status) ||
      !Number.isSafeInteger(record.snapshot.latestSeq) || record.snapshot.latestSeq < 0 || typeof record.snapshot.updatedAt !== 'string' ||
      (record.snapshot.activeRunId !== null && (typeof record.snapshot.activeRunId !== 'string' || !record.snapshot.activeRunId)) ||
      (record.abortPending !== undefined && typeof record.abortPending !== 'boolean') ||
      (record.durableReady !== undefined && typeof record.durableReady !== 'boolean') ||
      !Array.isArray(record.receipts) || record.receipts.length > 100 || !record.receipts.every((r: LocalToolReceipt) =>
        !!r && typeof r.id === 'string' && !!r.id && ['started', 'completed'].includes(r.state) &&
        (r.result === undefined || typeof r.result === 'string') && (r.error===undefined||typeof r.error==='boolean')) ||
      (record.resume!==undefined&&(!record.resume||typeof record.resume.originRunId!=='string'||typeof record.resume.prompt!=='string'||record.resume.prompt.length>128000||typeof record.resume.paused!=='boolean')) ||
      new Set(record.receipts.map((r: LocalToolReceipt) => r.id)).size !== record.receipts.length ||
      typeof record.accountId !== 'string' || typeof record.modelId !== 'string' || typeof record.thinkingLevel !== 'string')
      throw new Error('全局会话记录无法读取，原文件已保留');
    return record;
  }
  save(record: LocalAgentRecord): void {
    const path = this.path(record.taskId); const bytes = new util.TextEncoder().encodeInto(JSON.stringify(record));
    if (bytes.length > 24 * 1024 * 1024) throw new Error('全局会话上下文过大，请新建会话');
    const file = fileIo.openSync(path + '.tmp', fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      let offset = 0;
      while (offset < bytes.length) {
        const count = fileIo.writeSync(file.fd, bytes.slice(offset).buffer);
        if (count <= 0) throw new Error('全局会话记录未保存');
        offset += count;
      }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(path + '.tmp', path);
  }
  remove(id: string): void { const path = this.path(id); if (fileIo.accessSync(path)) fileIo.unlinkSync(path); if (fileIo.accessSync(path + '.tmp')) fileIo.unlinkSync(path + '.tmp'); }
}
