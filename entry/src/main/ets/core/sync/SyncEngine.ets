import { SyncCapture, SyncConflict, SyncDataPort, SyncItem, SyncReceipt, SyncRepository, SyncRevision,
  SYNC_KINDS, sameSyncValue, syncHeads, syncReceipt } from './SyncModels';

/** Immutable revisions preserve concurrent edits even when cloud transport uses last-write-wins. */
export class SyncEngine {
  pending: number = 0;
  private repository: SyncRepository;
  private data: SyncDataPort;
  private device: string;
  private newId: () => string;
  private clock: () => number;
  constructor(repository: SyncRepository, data: SyncDataPort,
    device: string, newId: () => string, clock: () => number = (): number => Date.now()) {
    this.repository = repository; this.data = data; this.device = device; this.newId = newId; this.clock = clock;
  }

  private revision(item: SyncItem, parents: string[]): SyncRevision {
    return { format: 1, id: this.newId(), key: item.key, kind: item.kind, label: item.label,
      payload: item.payload, deleted: item.deleted, parents: parents.slice(), device: this.device, modifiedAt: this.clock() };
  }
  async stage(): Promise<boolean> {
    const captured: SyncCapture = await this.data.capture();
    const receipts = await this.repository.receipts();
    const additions: SyncRevision[] = [];
    const items = captured.items.slice();
    receipts.forEach((receipt: SyncReceipt) => {
      if (!receipt.deleted && captured.complete.includes(receipt.kind) && !items.some((item: SyncItem) => item.key === receipt.key))
        items.push({ key: receipt.key, kind: receipt.kind, label: receipt.label, payload: '', deleted: true });
    });
    items.forEach((item: SyncItem) => {
      const old = receipts.find((receipt: SyncReceipt) => receipt.key === item.key);
      if (old && sameSyncValue(old, item)) return;
      const revision = this.revision(item, old?.heads ?? []);
      additions.push(revision);
      const receipt = syncReceipt(item, [revision.id]);
      const index = receipts.findIndex((value: SyncReceipt) => value.key === item.key);
      if (index >= 0) receipts[index] = receipt;
      else receipts.push(receipt);
    });
    if (additions.length) await this.repository.commit(additions, receipts);
    return additions.length > 0;
  }
  async synchronize(): Promise<SyncConflict[]> {
    // Save local edits against their last observed parents BEFORE downloading other devices' changes.
    await this.stage();
    await this.repository.synchronize();
    return this.merge();
  }
  async merge(): Promise<SyncConflict[]> {
    this.pending = 0;
    const available = (await this.data.capture()).complete;
    const revisions = await this.repository.revisions();
    const receipts = await this.repository.receipts();
    this.data.beginMerge?.(receipts);
    const conflicts: SyncConflict[] = [];
    const keys = Array.from(new Set(revisions.map((revision: SyncRevision) => revision.key)));
    const ordered = keys.sort((a: string, b: string): number => {
      const left = revisions.find((revision: SyncRevision) => revision.key === a)!;
      const right = revisions.find((revision: SyncRevision) => revision.key === b)!;
      return SYNC_KINDS.indexOf(left.kind) - SYNC_KINDS.indexOf(right.kind);
    });
    for (const key of ordered) {
      const versions = syncHeads(revisions.filter((revision: SyncRevision) => revision.key === key));
      if (!versions.length) throw new Error('SYNC_INVALID');
      const selected = versions[0];
      if (!available.includes(selected.kind)) continue;
      if (versions.some((revision: SyncRevision) => !sameSyncValue(revision, selected))) {
        conflicts.push({ key, kind: selected.kind, label: selected.label, versions }); continue;
      }
      const index = receipts.findIndex((receipt: SyncReceipt) => receipt.key === key);
      const previous = index >= 0 ? receipts[index] : undefined;
      if (!previous || !sameSyncValue(previous, selected)) {
        if (!await this.data.apply(selected, previous)) { this.pending++; continue; }
      }
      const next = syncReceipt(selected, versions.map((revision: SyncRevision) => revision.id));
      if (index >= 0) receipts[index] = next;
      else receipts.push(next);
    }
    await this.repository.commit([], receipts);
    return conflicts;
  }
  async resolve(key: string, selectedId: string, expectedIds: string[]): Promise<void> {
    await this.stage();
    const versions = syncHeads((await this.repository.revisions()).filter((revision: SyncRevision) => revision.key === key));
    const ids = versions.map((revision: SyncRevision) => revision.id).sort();
    if (JSON.stringify(ids) !== JSON.stringify(expectedIds.slice().sort())) throw new Error('SYNC_CONFLICT_CHANGED');
    const selected = versions.find((revision: SyncRevision) => revision.id === selectedId);
    if (!selected) throw new Error('SYNC_CONFLICT_CHANGED');
    const receipts = await this.repository.receipts();
    const previous = receipts.find((receipt: SyncReceipt) => receipt.key === key);
    if (!await this.data.apply(selected, previous)) throw new Error('SYNC_LOCAL_CHANGED');
    const resolution = this.revision(selected, ids);
    const next = receipts.filter((receipt: SyncReceipt) => receipt.key !== key).concat([syncReceipt(selected, [resolution.id])]);
    await this.repository.commit([resolution], next);
  }
}
