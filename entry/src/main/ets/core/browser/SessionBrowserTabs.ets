export interface SessionBrowserTab {
  taskId: string;
  hostId: string;
  resident: boolean;
  released: boolean;
  selected: boolean;
  expanded: boolean;
}

export const MAX_RESIDENT_BROWSER_TABS: number = 3;

/** Metadata only. The mounted ArkWeb component owns the page, not the workbench store. */
export function sessionBrowserTab(tabs: SessionBrowserTab[], taskId: string, hostId: string): SessionBrowserTab | undefined {
  return tabs.find((tab: SessionBrowserTab): boolean => tab.taskId === taskId && tab.hostId === hostId);
}

export function showSessionBrowser(tabs: SessionBrowserTab[], taskId: string, hostId: string, protectedTaskId: string = ''): SessionBrowserTab[] {
  const previous = sessionBrowserTab(tabs, taskId, hostId);
  const tab: SessionBrowserTab = { taskId, hostId, selected: true, expanded: true, resident: true,
    released: previous !== undefined && (!previous.resident || previous.released) };
  // A visit makes this tab most recent. Keys are independent of ordering, so live views are reused.
  const next = tabs.filter((item: SessionBrowserTab): boolean => item.taskId !== taskId).concat([tab]);
  let excess = next.filter((item: SessionBrowserTab): boolean => item.resident).length - MAX_RESIDENT_BROWSER_TABS;
  return next.map((item: SessionBrowserTab): SessionBrowserTab => {
    if (!item.resident || item === tab || item.taskId === protectedTaskId || excess <= 0) return item;
    excess--;
    return { taskId: item.taskId, hostId: item.hostId, resident: false, released: true,
      selected: item.selected, expanded: item.expanded };
  });
}

export function hideSessionBrowser(tabs: SessionBrowserTab[], tab: SessionBrowserTab, keepSelection: boolean): SessionBrowserTab[] {
  return tabs.map((item: SessionBrowserTab): SessionBrowserTab => item === tab ? {
    taskId: item.taskId, hostId: item.hostId, resident: item.resident, released: item.released,
    selected: keepSelection, expanded: false
  } : item);
}
