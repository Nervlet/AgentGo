export type WorkbenchPaneMode = 'chat' | 'split' | 'tools';
export const WORKBENCH_SPLIT_MIN_WIDTH: number = 600;

export function canSplitWorkbench(width: number): boolean {
  return width >= WORKBENCH_SPLIT_MIN_WIDTH;
}

/** Compact screens temporarily show one pane; they never change the wide-screen preference. */
export function workbenchPaneMode(width: number, toolsOpen: boolean, wideToolsMaximized: boolean): WorkbenchPaneMode {
  if (!toolsOpen) return 'chat';
  return canSplitWorkbench(width) && !wideToolsMaximized ? 'split' : 'tools';
}
