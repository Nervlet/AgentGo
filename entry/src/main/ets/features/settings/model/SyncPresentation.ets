import { localized } from '../../../shared/i18n/Localization';
import { SyncConflict, SyncKind, SyncPhase, SyncRevision } from '../../../core/sync/SyncModels';

export interface SyncVersionView { id: string; device: string; modifiedAt: number; deleted: boolean; }
export interface SyncConflictView { key: string; label: string; versions: SyncVersionView[]; }
export function syncPhaseLabel(phase: SyncPhase): string {
  switch (phase) {
    case 'off': return localized($r('app.string.sync_status_off'));
    case 'idle': return localized($r('app.string.sync_status_idle'));
    case 'syncing': return localized($r('app.string.sync_status_syncing'));
    case 'synced': return localized($r('app.string.sync_status_synced'));
    case 'conflict': return localized($r('app.string.sync_status_conflict'));
    case 'pending': return localized($r('app.string.sync_status_pending'));
    case 'credentials': return localized($r('app.string.sync_status_credentials'));
    case 'space': return localized($r('app.string.sync_status_space'));
    case 'account': return localized($r('app.string.sync_status_account'));
    case 'unavailable': return localized($r('app.string.sync_status_unavailable'));
    default: return localized($r('app.string.sync_status_error'));
  }
}
export function syncKindLabel(kind: SyncKind): string {
  switch (kind) {
    case 'preference': return localized($r('app.string.chat_default_model'));
    case 'credential': return localized($r('app.string.sync_kind_credential'));
    case 'host': return localized($r('app.string.sync_kind_host'));
    case 'model': return localized($r('app.string.sync_kind_model'));
    case 'project': return localized($r('app.string.sync_kind_project'));
    case 'session': return localized($r('app.string.sync_kind_session'));
    case 'order': return localized($r('app.string.sync_kind_order'));
    default: return localized($r('app.string.sync_kind_network'));
  }
}
/** Never put key material, subscription URLs, or serialized envelopes in the ArkUI state tree. */
export function syncConflictViews(conflicts: SyncConflict[]): SyncConflictView[] {
  return conflicts.map((conflict: SyncConflict): SyncConflictView => ({ key: conflict.key,
    label: conflict.label ? localized($r('app.string.sync_conflict_label'), syncKindLabel(conflict.kind), conflict.label) :
      syncKindLabel(conflict.kind),
    versions: conflict.versions.map((revision: SyncRevision): SyncVersionView => ({ id: revision.id,
      device: revision.device, modifiedAt: revision.modifiedAt, deleted: revision.deleted })) }));
}
export function syncDeviceLabel(device: string): string {
  const type = device.split(':')[0];
  if (type === 'phone') return localized($r('app.string.sync_device_phone'));
  if (type === 'tablet') return localized($r('app.string.sync_device_tablet'));
  if (type === '2in1' || type === 'pc') return localized($r('app.string.sync_device_pc'));
  return localized($r('app.string.sync_device_other'));
}
