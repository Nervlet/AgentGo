import { common } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { relationalStore } from '@kit.ArkData';
import { util } from '@kit.ArkTS';

export interface SqlBlob { blob: string; }
export type LocalSqlValue = string | number | null | SqlBlob;
export interface LocalStorageRequest {
  action?: string; sql?: string; bindings?: LocalSqlValue[]; transactionId?: string; requireExisting?: boolean;
}
class DatabaseOwner {
  runId: string; store: relationalStore.RdbStore; transactionId: string = '';
  transaction?: relationalStore.Transaction;
  constructor(runId: string, store: relationalStore.RdbStore) { this.runId = runId; this.store = store; }
}

/** Native ownership survives page changes. A retired engine cannot write through a new owner's connection. */
export class LocalDurableStorage {
  private context: common.UIAbilityContext;
  private owners: Map<string, DatabaseOwner> = new Map<string, DatabaseOwner>();
  private queue: Promise<void> = Promise.resolve();
  private base64: util.Base64Helper = new util.Base64Helper();
  constructor(context: common.UIAbilityContext) { this.context = context; }
  request(taskId: string, runId: string, packet: LocalStorageRequest): Promise<string> {
    const result = this.queue.then(() => this.execute(taskId, runId, packet));
    this.queue = result.then(() => {}, () => {}); return result;
  }
  private async release(taskId: string): Promise<void> {
    const owner = this.owners.get(taskId); if (!owner) return;
    this.owners.delete(taskId);
    try { if (owner.transaction) await owner.transaction.rollback(); }
    finally { await owner.store.close(); }
  }
  closeAll(): Promise<void> {
    const closing = this.queue.then(async () => {
      const ids = Array.from(this.owners.keys());
      for (const id of ids) await this.release(id);
    });
    this.queue = closing.catch(() => {}); return closing;
  }
  remove(taskId: string): Promise<void> {
    const removing = this.queue.then(async () => {
      if (!/^global-[A-Za-z0-9_-]{1,100}$/.test(taskId)) throw new Error('数据库会话标识无效');
      if (this.owners.has(taskId)) throw new Error('会话存储仍在使用');
      await relationalStore.deleteRdbStore(this.context, 'durable-' + taskId + '.db');
    });
    this.queue = removing.catch(() => {}); return removing;
  }
  private binding(value: LocalSqlValue): relationalStore.ValueType {
    if (value === null) return null;
    if (typeof value === 'string') return value;
    if (typeof value === 'number' && Number.isFinite(value)) return value;
    if (typeof value === 'object' && typeof (value as SqlBlob).blob === 'string') return this.base64.decodeSync((value as SqlBlob).blob);
    throw new Error('数据库参数无效');
  }
  private async execute(taskId: string, runId: string, packet: LocalStorageRequest): Promise<string> {
    if (!/^global-[A-Za-z0-9_-]{1,100}$/.test(taskId) || !runId) throw new Error('数据库会话标识无效');
    if (packet.action === 'open') {
      if (deviceInfo.sdkApiVersion < 14) throw new Error('手机 Agent 需要 HarmonyOS API 14 或更新版本');
      const previous = this.owners.get(taskId);
      if (previous?.runId === runId) return '';
      if (previous) throw new Error('会话存储仍由上一执行引擎持有');
      const store = await relationalStore.getRdbStore(this.context, {
        name: 'durable-' + taskId + '.db', securityLevel: relationalStore.SecurityLevel.S2
      });
      try {
        if (packet.requireExisting) {
          const schema = await store.querySql("SELECT name FROM sqlite_master WHERE type='table' AND name='durable_metadata'");
          try {
            if (schema.rowCount < 0) throw new Error('数据库查询失败，已有记录已保留');
            if (!schema.goToNextRow()) throw new Error('会话执行数据库缺失，已有记录已保留，请新建会话');
          }
          finally { schema.close(); }
        }
        await store.executeSql('PRAGMA synchronous = FULL');
      }
      catch (error) { await store.close(); throw error as Error; }
      this.owners.set(taskId, new DatabaseOwner(runId, store)); return '';
    }
    const owner = this.owners.get(taskId);
    if (!owner || owner.runId !== runId) throw new Error('数据库执行引擎已失效');
    if (packet.action === 'close') { await this.release(taskId); return ''; }
    if (packet.action === 'begin') {
      if (owner.transactionId || !packet.transactionId) throw new Error('数据库事务已存在或标识无效');
      // Store-level queries use a separate reader and cannot see uncommitted schema or writes.
      owner.transaction = await owner.store.createTransaction({ transactionType: relationalStore.TransactionType.IMMEDIATE });
      owner.transactionId = packet.transactionId; return '';
    }
    if ((packet.transactionId ?? '') !== owner.transactionId) throw new Error('数据库事务已失效');
    if (packet.action === 'commit' || packet.action === 'rollback') {
      if (!owner.transaction) throw new Error('数据库事务未开始');
      if (packet.action === 'commit') await owner.transaction.commit(); else await owner.transaction.rollback();
      owner.transaction = undefined; owner.transactionId = ''; return '';
    }
    if (!packet.sql || packet.sql.length > 128000 || (packet.bindings?.length ?? 0) > 1000) throw new Error('数据库请求无效');
    const values: relationalStore.ValueType[] = (packet.bindings ?? []).map((value: LocalSqlValue): relationalStore.ValueType => this.binding(value));
    if (packet.action === 'exec' || packet.action === 'run') {
      if (owner.transaction) await owner.transaction.execute(packet.sql, values);
      else await owner.store.executeSql(packet.sql, values);
      return '';
    }
    if (packet.action !== 'get' && packet.action !== 'all') throw new Error('数据库操作不支持');
    const result = owner.transaction ? await owner.transaction.querySql(packet.sql, values) : await owner.store.querySql(packet.sql, values);
    const rows: Record<string, LocalSqlValue>[] = [];
    try {
      if (result.rowCount < 0) throw new Error('数据库查询失败，已有记录已保留');
      while (result.goToNextRow()) {
        const source = result.getRow(); const row: Record<string, LocalSqlValue> = {};
        for (const key of result.columnNames) {
          const value = source[key];
          if (value === null) row[key] = null;
          else if (typeof value === 'string') row[key] = value;
          else if (typeof value === 'number') row[key] = value;
          else if (value instanceof Uint8Array) row[key] = { blob: this.base64.encodeToStringSync(value) };
          else throw new Error('数据库列类型不支持');
        }
        rows.push(row);
        if (packet.action === 'get') break;
      }
    } finally { result.close(); }
    return JSON.stringify(packet.action === 'get' ? rows[0] ?? null : rows);
  }
}
