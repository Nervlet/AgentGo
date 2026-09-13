const COMPACT_WIDTH = 680;
const RAIL_WIDTH = 48;
const PROJECT_WIDTH = 240; // Full expanded navigation, including the rail.
const MIN_PANE_WIDTH = 280;
const DEFAULT_RATIO = 0.52;
const clamp = (value, minimum, maximum) => Math.min(maximum, Math.max(minimum, value));

/**
 * Resolve geometry without changing any user preference.
 * projectWidth includes railWidth. Only a docked project panel takes up its full
 * width; an overlay floats above the main area. The splitter overlays the pane
 * boundary rather than adding another width to the row.
 */
export function resolveLayout({
  width = 0,
  projectsExpanded = false,
  toolsOpen = true,
  focus = 'none',
  compactPane = 'chat',
  ratio = DEFAULT_RATIO
} = {}) {
  const available = typeof width === 'number' && Number.isFinite(width) ? Math.max(0, width) : 0;
  const compact = available < COMPACT_WIDTH;
  const railWidth = compact ? 0 : RAIL_WIDTH;
  const expanded = projectsExpanded === true;
  // Keep docking stable while temporarily focusing a pane or closing tools.
  const canDock = !compact && available >= PROJECT_WIDTH + MIN_PANE_WIDTH * 2;
  const projectMode = expanded ? (canDock ? 'docked' : 'overlay') : (compact ? 'hidden' : 'rail');
  const projectWidth = expanded ? Math.min(PROJECT_WIDTH, available) : railWidth;
  const mainWidth = Math.max(0, available - (projectMode === 'docked' ? projectWidth : railWidth));

  let showChat = true, showTools = false;
  if (toolsOpen !== false) {
    if (compact) {
      showTools = compactPane === 'tools';
      showChat = !showTools;
    } else {
      showChat = focus !== 'tools';
      showTools = focus !== 'chat';
    }
  }
  const showSplitter = showChat && showTools;
  let chatWidth = showChat ? mainWidth : 0;
  let toolsWidth = showTools ? mainWidth : 0;
  if (showSplitter) {
    const preferredRatio = typeof ratio === 'number' && Number.isFinite(ratio) ? clamp(ratio, 0.35, 0.65) : DEFAULT_RATIO;
    chatWidth = clamp(Math.round(mainWidth * preferredRatio), MIN_PANE_WIDTH, mainWidth - MIN_PANE_WIDTH);
    toolsWidth = mainWidth - chatWidth;
  }

  return { compact, projectMode, railWidth, projectWidth, chatWidth, toolsWidth, showChat, showTools, showSplitter };
}
