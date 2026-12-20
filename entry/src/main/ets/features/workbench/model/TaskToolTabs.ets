import { ProjectWorkspace, ToolSession, activeWorkspaceTool } from '../../../core/workspace/WorkbenchModels';

export const BROWSER_VIEW: string = 'task-browser-view';

export interface TaskToolTabs {
  workspaceId: string;
  ids: string[];
  activeId: string;
  expanded: boolean;
}

/** View state belongs to the task. Resource lifetimes belong to the workspace and browser runtimes. */
export function taskToolTabs(workspace: ProjectWorkspace, saved: TaskToolTabs | undefined,
  browserSelected: boolean, browserExpanded: boolean, browserAvailable: boolean, dockTerminals: boolean = false): TaskToolTabs {
  const valid = (id: string): boolean => id === BROWSER_VIEW ? browserAvailable :
    workspace.tabs.some((tab: ToolSession) => tab.id === id && tab.kind !== 'browser' && !(dockTerminals && tab.kind === 'terminal'));
  const previous = saved?.workspaceId === workspace.id ? saved : undefined;
  const ids = previous ? previous.ids.filter(valid) : [];
  const initial = activeWorkspaceTool(workspace);
  const fallback = workspace.tabs.find((tab: ToolSession) => tab.kind === 'tree')?.id ?? '';
  // An empty selection means the last tab was dismissed. Do not turn a retained session into an open tab.
  const unopened = !workspace.activeTabId || (dockTerminals && initial?.kind === 'terminal') || (workspace.toolsVisible === false && initial?.kind === 'tree');
  const firstTab = unopened ? '' : initial && valid(initial.id) ? initial.id : fallback;
  const activeId = browserSelected && browserAvailable ? BROWSER_VIEW :
    (previous ? (valid(previous.activeId) ? previous.activeId : ids[0] ?? '') : firstTab);
  if (activeId && !ids.includes(activeId)) ids.push(activeId);
  const terminalOnly = dockTerminals && initial?.kind === 'terminal' && !ids.length;
  return { workspaceId: workspace.id, ids, activeId,
    expanded: activeId === BROWSER_VIEW ? browserExpanded : previous?.expanded ?? (!terminalOnly && workspace.toolsVisible !== false) };
}

export function dismissToolTab(tabs: TaskToolTabs, id: string, others: boolean): TaskToolTabs {
  const index = tabs.ids.indexOf(id);
  if (index < 0) return tabs;
  const ids = others ? [id] : tabs.ids.filter((item: string) => item !== id);
  const activeId = others ? id : tabs.activeId !== id ? tabs.activeId : ids[index] ?? ids[index - 1] ?? '';
  return { workspaceId: tabs.workspaceId, ids, activeId, expanded: tabs.expanded };
}
