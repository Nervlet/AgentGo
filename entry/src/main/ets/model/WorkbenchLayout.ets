export type WorkbenchPaneMode = 'chat' | 'split' | 'tools';
export const WORKBENCH_SPLIT_MIN_WIDTH: number = 600;
export const WORKBENCH_PROJECT_WIDTH: number = 192;
export const WORKBENCH_DIVIDER_WIDTH: number = 8;

// Budget the rail, project list and both panes together before choosing a layout.
export function canDockWorkbenchProjects(viewportWidth: number): boolean {
  return viewportWidth >= WORKBENCH_PROJECT_WIDTH + WORKBENCH_SPLIT_MIN_WIDTH;
}

export function workbenchContentWidth(viewportWidth: number, projectsDocked: boolean): number {
  return Math.max(0, viewportWidth - (projectsDocked ? WORKBENCH_PROJECT_WIDTH : 0));
}

export function workbenchChatWidth(contentWidth: number, ratio: number): number {
  return Math.max(280, Math.min(contentWidth - WORKBENCH_DIVIDER_WIDTH - 308,
    (contentWidth - WORKBENCH_DIVIDER_WIDTH) * ratio));
}

export function canSplitWorkbench(width: number): boolean {
  return width >= WORKBENCH_SPLIT_MIN_WIDTH;
}

/** Compact screens temporarily show one pane; they never change the wide-screen preference. */
export function workbenchPaneMode(width: number, toolsOpen: boolean, wideToolsMaximized: boolean): WorkbenchPaneMode {
  if (!toolsOpen) return 'chat';
  return canSplitWorkbench(width) && !wideToolsMaximized ? 'split' : 'tools';
}

export type WorkbenchLayoutAction = 'projects' | 'tools' | 'rail' | 'split' | 'maximize';
