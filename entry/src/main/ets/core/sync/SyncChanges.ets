/** Only announces successful persistence; callers never pass secrets or UI drafts. */
export class SyncChanges {
  private static listeners: Set<() => void> = new Set<() => void>();
  static subscribe(listener: () => void): () => void {
    SyncChanges.listeners.add(listener);
    return (): void => { SyncChanges.listeners.delete(listener); };
  }
  static saved(): void { SyncChanges.listeners.forEach((listener: () => void) => { try { listener(); } catch (_) {} }); }
}
