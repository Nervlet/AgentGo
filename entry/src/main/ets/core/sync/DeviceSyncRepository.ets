import { common } from '@kit.AbilityKit';
import { relationalStore, cloudData } from '@kit.ArkData';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { SyncReceipt, SyncRepository, SyncRevision, validSyncRevision } from './SyncModels';

export const SYNC_DATABASE = 'agentgo_sync.db';
export const SYNC_TABLE = 'SyncRevision';
export const SYNC_SECRET_TABLE = 'SyncSecretRevision';
const MAX_REVISIONS = 20000;

/** Local encryption protects the staging area; cloud's envelope field must be Encrypted String. */
export class DeviceSyncRepository implements SyncRepository {
  private opening?: Promise<relationalStore.RdbStore>;
  private syncing?: Promise<void>;
  private notification?: () => void;
  private trigger?: (info: cloudData.AutoSyncTriggerInfo) => void;
  private context: common.UIAbilityContext;
  private secrets: () => boolean;
  constructor(context: common.UIAbilityContext, secrets: () => boolean = (): boolean => false) {
    this.context = context; this.secrets = secrets;
  }
  private open(): Promise<relationalStore.RdbStore> {
    if (!this.opening) this.opening = this.create().catch((error: Error) => { this.opening = undefined; throw error; });
    return this.opening;
  }
  private async create(): Promise<relationalStore.RdbStore> {
    const store = await relationalStore.getRdbStore(this.context,
      { name: SYNC_DATABASE, securityLevel: relationalStore.SecurityLevel.S3, encrypt: true, autoCleanDirtyData: false });
    await store.executeSql('CREATE TABLE IF NOT EXISTS SyncRevision(id TEXT PRIMARY KEY, envelope TEXT)');
    await store.executeSql('CREATE TABLE IF NOT EXISTS SyncSecretRevision(id TEXT PRIMARY KEY, envelope TEXT)');
    await store.executeSql('CREATE TABLE IF NOT EXISTS SyncLocal(id TEXT PRIMARY KEY, value TEXT)');
    await store.setDistributedTables([SYNC_TABLE, SYNC_SECRET_TABLE],
      relationalStore.DistributedType.DISTRIBUTED_CLOUD, { autoSync: false });
    store.on('dataChange', relationalStore.SubscribeType.SUBSCRIBE_TYPE_CLOUD, (_accounts: string[]) => this.notification?.());
    if (deviceInfo.sdkApiVersion >= 26) {
      const trigger = (_info: cloudData.AutoSyncTriggerInfo): void => { this.notification?.(); };
      try { cloudData.onAutoSyncTrigger(trigger); this.trigger = trigger; } catch (_) {}
    }
    return store;
  }
  onChange(listener: () => void): void { this.notification = listener; }
  async verifyOwner(owner: string): Promise<void> {
    const existing = await this.local('owner');
    if (existing && existing !== owner || !existing && (await this.revisions()).length > 0) throw new Error('SYNC_ACCOUNT');
    if (!existing) await this.saveLocal('owner', owner);
  }
  async local(key: string): Promise<string> {
    const store = await this.open();
    const rows = await store.query(new relationalStore.RdbPredicates('SyncLocal').equalTo('id', key), ['value']);
    try { return rows.goToFirstRow() ? rows.getString(0) : ''; } finally { rows.close(); }
  }
  async saveLocal(key: string, value: string): Promise<void> {
    await (await this.open()).insert('SyncLocal', { id: key, value }, relationalStore.ConflictResolution.ON_CONFLICT_REPLACE);
  }
  async revisions(): Promise<SyncRevision[]> {
    const result: SyncRevision[] = [];
    let totalCharacters = 0;
    for (const table of [SYNC_TABLE, SYNC_SECRET_TABLE]) {
      const rows = await (await this.open()).query(new relationalStore.RdbPredicates(table), ['id', 'envelope']);
      try {
      if (result.length + rows.rowCount > MAX_REVISIONS) throw new Error('SYNC_LIMIT');
      while (rows.goToNextRow()) {
        const text = rows.getString(1);
        if (text.length > 1600000) throw new Error('SYNC_INVALID');
        totalCharacters += text.length;
        if (totalCharacters > 32 * 1024 * 1024) throw new Error('SYNC_LIMIT');
        const value = JSON.parse(text) as SyncRevision;
        if (!validSyncRevision(value) || value.id !== rows.getString(0) ||
          (value.kind === 'credential' || value.kind === 'network') !== (table === SYNC_SECRET_TABLE)) throw new Error('SYNC_INVALID');
        result.push(value);
      }
      } finally { rows.close(); }
    }
    return result;
  }
  async receipts(): Promise<SyncReceipt[]> {
    const text = await this.local('receipts');
    return text ? JSON.parse(text) as SyncReceipt[] : [];
  }
  async commit(revisions: SyncRevision[], receipts: SyncReceipt[]): Promise<void> {
    const store = await this.open();
    store.beginTransaction();
    try {
      for (const revision of revisions) {
        if (!validSyncRevision(revision)) throw new Error('SYNC_INVALID');
        const table = revision.kind === 'credential' || revision.kind === 'network' ? SYNC_SECRET_TABLE : SYNC_TABLE;
        await store.insert(table, { id: revision.id, envelope: JSON.stringify(revision) },
          relationalStore.ConflictResolution.ON_CONFLICT_IGNORE);
      }
      await store.insert('SyncLocal', { id: 'receipts', value: JSON.stringify(receipts) },
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE);
      store.commit();
    } catch (error) { store.rollBack(); throw error as Error; }
  }
  synchronize(): Promise<void> {
    if (!this.syncing) this.syncing = this.sync().finally(() => { this.syncing = undefined; });
    return this.syncing;
  }
  private async sync(): Promise<void> {
    const store = await this.open();
    await new Promise<void>((resolve, reject) => {
      let settled = false;
      const timer = setTimeout(() => { settled = true; reject(new Error('SYNC_TIMEOUT')); }, 45000);
      const finish = (code: number): void => {
        if (settled) return;
        settled = true; clearTimeout(timer);
        if (code === 0) resolve();
        else reject(new Error('SYNC_CLOUD_' + code));
      };
      const tables = this.secrets() ? [SYNC_TABLE, SYNC_SECRET_TABLE] : [SYNC_TABLE];
      try { store.cloudSync(relationalStore.SyncMode.SYNC_MODE_TIME_FIRST, tables,
        (progress: relationalStore.ProgressDetails): void => {
          if (progress.schedule === relationalStore.Progress.SYNC_FINISH) finish(progress.code);
        }, (error: BusinessError): void => { if (error) finish(error.code); }); }
      catch (error) { clearTimeout(timer); settled = true; reject(error as Error); }
    });
  }
  async close(): Promise<void> {
    this.notification = undefined;
    if (this.trigger) { try { cloudData.offAutoSyncTrigger(this.trigger); } catch (_) {} this.trigger = undefined; }
    const opening = this.opening; this.opening = undefined;
    if (opening) { try { (await opening).close(); } catch (_) {} }
  }
}
