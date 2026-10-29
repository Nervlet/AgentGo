/**
 * Window-level width breakpoints (vp), following HarmonyOS compact / medium / expanded classes.
 * Window decisions (split list/detail, docked sidebars, dialog margins) use these; components that
 * adapt to their own measured container width keep local thresholds instead.
 */
export const WINDOW_MEDIUM_MIN_WIDTH: number = 600;
export const WINDOW_EXPANDED_MIN_WIDTH: number = 840;

export type WindowSizeClass = 'compact' | 'medium' | 'expanded';

export function windowSizeClass(width: number): WindowSizeClass {
  if (!Number.isFinite(width) || width < WINDOW_MEDIUM_MIN_WIDTH) return 'compact';
  return width < WINDOW_EXPANDED_MIN_WIDTH ? 'medium' : 'expanded';
}

/** List and detail fit side by side from the medium class upward. */
export function windowSupportsSplit(width: number): boolean {
  return windowSizeClass(width) !== 'compact';
}
