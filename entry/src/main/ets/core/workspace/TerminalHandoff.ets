import { localized } from '../../shared/i18n/Localization';
import { PersistedWorkbench, ProjectWorkspace, TaskSession, ToolSession, workspaceKey } from './WorkbenchModels';

/** Attach an already authenticated, manager-owned terminal without starting another SSH connection. */
export function attachSetupTerminal(state: PersistedWorkbench, sessionId: string): PersistedWorkbench {
  if (!sessionId.trim() || /[\r\n\0]/.test(sessionId)) throw new Error(localized($r('app.string.workspace_invalid_terminal_identifier_2')));
  const task = state.tasks.find((item: TaskSession) => item.id === state.selectedTaskId);
  if (!task) throw new Error(localized($r('app.string.workspace_select_a_session_to_use_first')));
  const key = workspaceKey(task.hostId, task.directory);
  const workspace = state.workspaces.find((item: ProjectWorkspace) => item.id === key);
  if (!workspace) throw new Error(localized($r('app.string.workspace_the_current_session_s_workspace_does_not_exist')));
  if (state.workspaces.some((item: ProjectWorkspace) => item.id !== key && item.tabs.some((tab: ToolSession) => tab.id === sessionId))) {
    throw new Error(localized($r('app.string.workspace_this_terminal_already_belongs_to_another_workspace')));
  }
  const existing = workspace.tabs.find((tab: ToolSession) => tab.id === sessionId);
  if (existing && existing.kind !== 'terminal') throw new Error(localized($r('app.string.workspace_the_terminal_identifier_conflicts_with_another_tool')));
  const tabs: ToolSession[] = workspace.tabs.slice();
  if (!existing) {
    let number = 1;
    tabs.forEach((tab: ToolSession) => {
      if (tab.kind !== 'terminal') return;
      const match = /(\d+)$/.exec(tab.label);
      if (match) number = Math.max(number, Number(match[1]) + 1);
    });
    tabs.push({ id: sessionId, kind: 'terminal', label: localized($r('app.string.workspace_terminal_number'), number) });
  }
  const updated: ProjectWorkspace = { id: workspace.id, hostId: workspace.hostId, directory: workspace.directory,
    tabs, activeTabId: sessionId, activeTerminalId: sessionId, toolsVisible: true };
  return { version: state.version, hosts: state.hosts, projects: state.projects, tasks: state.tasks,
    workspaces: state.workspaces.map((item: ProjectWorkspace) => item.id === key ? updated : item),
    selectedTaskId: state.selectedTaskId, setupDraft: state.setupDraft, projectNavigation: state.projectNavigation };
}
