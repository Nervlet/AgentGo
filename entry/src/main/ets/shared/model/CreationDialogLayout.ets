import { windowSupportsSplit } from './WindowLayout';

export interface CreationDialogSize {
  width: number;
  height: number;
}

/** Use the available window, including its resized height above the keyboard. */
export function creationDialogSize(width: number, height: number, project: boolean, directoryPicker: boolean = false): CreationDialogSize {
  const availableWidth = Number.isFinite(width) ? Math.max(0, width) : 0;
  const availableHeight = Number.isFinite(height) ? Math.max(0, height) : 0;
  const margin = windowSupportsSplit(availableWidth) ? 24 : 12;
  return {
    width: Math.min(directoryPicker ? 720 : project ? 520 : 440, Math.max(0, availableWidth - margin * 2)),
    height: Math.min(directoryPicker ? 560 : project ? 420 : 340, Math.max(0, availableHeight - 24))
  };
}

/** Chat and project management: a compact dialog that may use the full height above the keyboard. */
export function managementDialogSize(width: number, height: number): CreationDialogSize {
  const availableWidth = Number.isFinite(width) ? Math.max(0, width) : 0;
  const availableHeight = Number.isFinite(height) ? Math.max(0, height) : 0;
  const margin = windowSupportsSplit(availableWidth) ? 24 : 12;
  return { width: Math.min(440, Math.max(0, availableWidth - margin * 2)), height: Math.min(640, Math.max(0, availableHeight - 24)) };
}
