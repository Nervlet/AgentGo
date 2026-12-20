import { ProjectWorkspace, ToolSession } from '../../../core/workspace/WorkbenchModels';

/** Only the layout belongs to the chat. SSH sessions still belong to the project workspace. */
export interface TerminalDock {
  taskId: string;
  workspaceId: string;
  ids: string[];
  selected: string;
  pair: string[];
  open: boolean;
}

export function emptyDock(taskId: string = '', workspaceId: string = ''): TerminalDock {
  return { taskId, workspaceId, ids: [], selected: '', pair: [], open: false };
}

export function restoreDock(taskId: string, workspace: ProjectWorkspace, saved: TerminalDock | undefined, right: string[]): TerminalDock {
  if (!saved || saved.taskId !== taskId || saved.workspaceId !== workspace.id || !workspace.hostId) return emptyDock(taskId, workspace.id);
  const ids = saved.ids.filter((id: string) => !right.includes(id) &&
    workspace.tabs.some((tab: ToolSession) => tab.id === id && tab.kind === 'terminal'));
  if (!ids.length) return emptyDock(taskId, workspace.id);
  const selected = ids.includes(saved.selected) ? saved.selected : ids[ids.length - 1];
  const paired = saved.pair.includes(selected) && saved.pair.every((id: string) => ids.includes(id));
  return { taskId, workspaceId: workspace.id, ids, selected, pair: paired ? saved.pair.slice() : [], open: saved.open };
}

export function dockSelection(dock: TerminalDock, id: string, split: boolean = false): TerminalDock {
  const ids = dock.ids.includes(id) ? dock.ids.slice() : dock.ids.concat([id]);
  let pair: string[] = [];
  if (split && dock.selected && dock.selected !== id) pair = [dock.selected, id];
  else if (dock.pair.includes(id)) pair = dock.pair.slice();
  return { taskId: dock.taskId, workspaceId: dock.workspaceId, ids, selected: id, pair, open: true };
}

export function setDockOpen(dock: TerminalDock, open: boolean): TerminalDock {
  return { taskId: dock.taskId, workspaceId: dock.workspaceId, ids: dock.ids.slice(), selected: dock.selected, pair: dock.pair.slice(), open };
}

export function toggleDockSplit(dock: TerminalDock): TerminalDock {
  const next = setDockOpen(dock, true);
  const other = dock.ids.slice().reverse().find((id: string) => id !== dock.selected);
  next.pair = dock.pair.length || !other ? [] : dock.ids.filter((id: string) => id === dock.selected || id === other);
  return next;
}

// Let the IME temporarily compress the dock without changing the user's preferred height.
export function dockHeight(height: number, preferred: number): number {
  if (height < 360) return 0;
  return Math.round(Math.min(Math.max(128, height - 244), Math.max(164, preferred || height * 0.34)));
}

export function dockCanSplit(width: number): boolean { return width >= 440; }
