import { WINDOW_MEDIUM_MIN_WIDTH } from '../../shared/model/WindowLayout';

export type WorkbenchPaneMode = 'chat' | 'split' | 'tools';
export const WORKBENCH_SPLIT_MIN_WIDTH: number = WINDOW_MEDIUM_MIN_WIDTH;
export const WORKBENCH_PROJECT_WIDTH: number = 230;
export const WORKBENCH_DIVIDER_WIDTH: number = 1;
export const WORKBENCH_TOOL_MIN_WIDTH: number = 308;
export const FULLSCREEN_TOOL_ACTION_HEIGHT: number = 48;

export interface ToolContentInsets {
  top: number;
  right: number;
  bottom: number;
  left: number;
}

/** Keep all terminal columns; vertical breathing room reduces rounded-corner clipping.
 * Side cutouts may cover cells: fullscreen terminals deliberately do not reserve space for them. */
export function fullscreenTerminalInsets(fullscreen: boolean): ToolContentInsets {
  return { top: fullscreen ? 16 : 0, right: 0, bottom: fullscreen ? 16 : 0, left: 0 };
}

/** Fullscreen content clears reported cutouts without adding a fixed border around the viewport. */
export function fullscreenToolInsets(fullscreen: boolean, top: number, right: number, bottom: number, left: number): ToolContentInsets {
  if (!fullscreen) return { top: 0, right: 0, bottom: 0, left: 0 };
  return { top: Math.max(0, Number.isFinite(top) ? top : 0), right: Math.max(0, Number.isFinite(right) ? right : 0),
    bottom: Math.max(0, Number.isFinite(bottom) ? bottom : 0), left: Math.max(0, Number.isFinite(left) ? left : 0) };
}

// Budget the rail, project list and both panes together before choosing a layout.
export function canDockWorkbenchProjects(viewportWidth: number): boolean {
  return viewportWidth >= WORKBENCH_PROJECT_WIDTH + WORKBENCH_SPLIT_MIN_WIDTH;
}

export function projectPaneWidth(viewportWidth: number, width: number): number {
  return Math.min(Math.max(218, Math.min(340, width)), Math.max(0, viewportWidth - WORKBENCH_SPLIT_MIN_WIDTH));
}

export function workbenchContentWidth(viewportWidth: number, projectsDocked: boolean, width: number = WORKBENCH_PROJECT_WIDTH): number {
  return Math.max(0, viewportWidth - (projectsDocked ? width : 0));
}

export function workbenchChatWidth(contentWidth: number, ratio: number): number {
  return Math.max(280, Math.min(contentWidth - WORKBENCH_DIVIDER_WIDTH - WORKBENCH_TOOL_MIN_WIDTH,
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

/** Reuse the gesture-bar band while keeping controls clear of the screen-edge gesture target. */
export function workbenchBottomExtension(navigationBottom: number, keyboardVisible: boolean, fullscreen: boolean): number {
  if (keyboardVisible || fullscreen || !Number.isFinite(navigationBottom)) return 0;
  return Math.max(0, navigationBottom - 12);
}

export interface WorkbenchSplitPreview {
  chatWidth: number;
  overdrag: number;
  progress: number;
}

/** Keep the tool surface readable; excess travel slides it out with resistance. */
export function workbenchSplitPreview(contentWidth: number, startChatWidth: number, offsetX: number): WorkbenchSplitPreview {
  const available = Math.max(1, contentWidth - WORKBENCH_DIVIDER_WIDTH);
  const requested = startChatWidth + (Number.isFinite(offsetX) ? offsetX : 0);
  const chatWidth = workbenchChatWidth(contentWidth, requested / available);
  const excess = Math.max(0, requested - chatWidth);
  const overdrag = Math.min(WORKBENCH_TOOL_MIN_WIDTH, excess * 0.78);
  return { chatWidth, overdrag, progress: overdrag / WORKBENCH_TOOL_MIN_WIDTH };
}
