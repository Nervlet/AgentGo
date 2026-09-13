export interface CreationDialogSize {
  width: number;
  height: number;
}

/** Use the available window, including its resized height above the keyboard. */
export function creationDialogSize(width: number, height: number, project: boolean): CreationDialogSize {
  const availableWidth = Number.isFinite(width) ? Math.max(0, width) : 0;
  const availableHeight = Number.isFinite(height) ? Math.max(0, height) : 0;
  const margin = availableWidth < 600 ? 12 : 24;
  return {
    width: Math.min(project ? 520 : 440, Math.max(0, availableWidth - margin * 2)),
    height: Math.min(project ? 420 : 340, Math.max(0, availableHeight - 24))
  };
}

export interface NewSessionDraft {
  projectId: string;
  name: string;
}
