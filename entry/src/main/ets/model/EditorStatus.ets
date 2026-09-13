/** UI-only status. Never pass credential material to navigation or persistence. */
export interface EditorStatus {
  dirty: boolean;
  busy: boolean;
}
export type EditorLeaveDecision = 'allow' | 'confirm' | 'busy';
export function editorLeaveDecision(status: EditorStatus): EditorLeaveDecision {
  return status.busy ? 'busy' : status.dirty ? 'confirm' : 'allow';
}
export function credentialEditorDirty(page: string, name: string, savedName: string,
  hasSecret: boolean, hasPassphrase: boolean, updating: boolean): boolean {
  if (page === 'list') return false;
  if (page === 'detail') return name.trim() !== savedName || (updating && (hasSecret || hasPassphrase));
  return name.trim().length > 0 || hasSecret || hasPassphrase;
}
