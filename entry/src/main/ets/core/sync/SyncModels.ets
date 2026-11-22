export type SyncKind = 'credential' | 'host' | 'model' | 'project' | 'session' | 'order' | 'network' | 'preference';
export const SYNC_KINDS: SyncKind[] = ['credential', 'host', 'model', 'project', 'session', 'order', 'network', 'preference'];

export interface SyncItem {
  key: string;
  kind: SyncKind;
  label: string;
  payload: string;
  deleted: boolean;
}
export interface SyncRevision extends SyncItem {
  format: number;
  id: string;
  parents: string[];
  device: string;
  modifiedAt: number;
}
export interface SyncReceipt {
  key: string;
  kind: SyncKind;
  label: string;
  payload: string;
  deleted: boolean;
  heads: string[];
}
export interface SyncCapture { items: SyncItem[]; complete: SyncKind[]; }
export interface SyncConflict { key: string; kind: SyncKind; label: string; versions: SyncRevision[]; }
export interface SyncSettings {
  enabled: boolean;
  secrets: boolean;
  owner: string;
  device: string;
  lastSyncedAt: number;
}
export type SyncPhase = 'off' | 'idle' | 'syncing' | 'synced' | 'conflict' | 'pending' | 'credentials' |
  'space' | 'account' | 'unavailable' | 'error';
export interface SyncStatus {
  phase: SyncPhase;
  settings: SyncSettings;
  conflicts: SyncConflict[];
}
export interface SyncRepository {
  revisions(): Promise<SyncRevision[]>;
  receipts(): Promise<SyncReceipt[]>;
  commit(revisions: SyncRevision[], receipts: SyncReceipt[]): Promise<void>;
  synchronize(): Promise<void>;
}
export interface SyncDataPort {
  capture(): Promise<SyncCapture>;
  beginMerge?(receipts: SyncReceipt[]): void;
  /** Recheck the current local value before applying; false leaves that item pending. */
  apply(item: SyncItem, expected?: SyncReceipt): Promise<boolean>;
}

export function sameSyncValue(a: SyncItem | SyncReceipt, b: SyncItem | SyncReceipt): boolean {
  return a.deleted === b.deleted && a.payload === b.payload;
}
export function syncHeads(revisions: SyncRevision[]): SyncRevision[] {
  const ancestors = new Set<string>();
  revisions.forEach((revision: SyncRevision) => revision.parents.forEach((id: string) => ancestors.add(id)));
  return revisions.filter((revision: SyncRevision) => !ancestors.has(revision.id));
}
export function validSyncRevision(value: SyncRevision): boolean {
  return !!value && value.format === 1 && typeof value.id === 'string' && /^[a-zA-Z0-9-]{1,100}$/.test(value.id) &&
    typeof value.key === 'string' && value.key.length <= 220 && value.key.startsWith(value.kind + '/') &&
    SYNC_KINDS.includes(value.kind) && typeof value.label === 'string' && value.label.length <= 256 &&
    typeof value.payload === 'string' && value.payload.length <= 1500000 && typeof value.deleted === 'boolean' &&
    (!value.deleted || value.payload === '') && Array.isArray(value.parents) && value.parents.length <= 100 &&
    value.parents.every((id: string) => typeof id === 'string' && /^[a-zA-Z0-9-]{1,100}$/.test(id) && id !== value.id) &&
    typeof value.device === 'string' && value.device.length <= 100 && Number.isSafeInteger(value.modifiedAt) && value.modifiedAt >= 0;
}

export function syncReceipt(item: SyncItem, heads: string[]): SyncReceipt {
  return { key: item.key, kind: item.kind, label: item.label, payload: item.payload, deleted: item.deleted, heads: heads.slice() };
}
