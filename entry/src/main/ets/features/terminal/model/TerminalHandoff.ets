import { PersistedWorkbench, ProjectWorkspace, TaskSession, ToolSession, workspaceKey } from '../../../core/workspace/WorkbenchModels';

/** Attach an already authenticated, manager-owned terminal without starting another SSH connection.
 * previousWorkspaceIds must be captured before finishSetup. Omitting it never removes a tab.
 */
export function attachSetupTerminal(state: PersistedWorkbench, sessionId: string,
  previousWorkspaceIds?: string[]): PersistedWorkbench {
  if (!sessionId.trim() || /[\r\n\0]/.test(sessionId)) throw new Error('终端标识无效');
  const task = state.tasks.find((item: TaskSession) => item.id === state.selectedTaskId);
  if (!task) throw new Error('请先选择要使用的会话');
  const key = workspaceKey(task.hostId, task.directory);
  const workspace = state.workspaces.find((item: ProjectWorkspace) => item.id === key);
  if (!workspace) throw new Error('当前会话的工作区不存在');
  if (state.workspaces.some((item: ProjectWorkspace) => item.id !== key && item.tabs.some((tab: ToolSession) => tab.id === sessionId))) {
    throw new Error('这个终端已属于其他工作区');
  }
  const existing = workspace.tabs.find((tab: ToolSession) => tab.id === sessionId);
  if (existing && existing.kind !== 'terminal') throw new Error('终端标识与其他工具冲突');
  const first = workspace.tabs[0];
  const freshPlaceholder = previousWorkspaceIds !== undefined && !previousWorkspaceIds.includes(key) &&
    workspace.tabs.length === 1 && first.kind === 'terminal' && first.label === '终端 1' &&
    first.input === '' && first.output === '' && first.filePath === '' && workspace.activeTabId === first.id &&
    (!workspace.activeTerminalId || workspace.activeTerminalId === first.id) && workspace.toolsVisible !== true;
  const tabs: ToolSession[] = freshPlaceholder && !existing ? [] : workspace.tabs.slice();
  if (!existing) {
    let number = 1;
    tabs.forEach((tab: ToolSession) => {
      if (tab.kind !== 'terminal') return;
      const match = /^终端 (\d+)$/.exec(tab.label);
      if (match) number = Math.max(number, Number(match[1]) + 1);
    });
    tabs.push({ id: sessionId, kind: 'terminal', label: '终端 ' + number, input: '', output: '', filePath: '' });
  }
  const updated: ProjectWorkspace = { id: workspace.id, hostId: workspace.hostId, directory: workspace.directory,
    tabs, activeTabId: sessionId, activeTerminalId: sessionId, toolsVisible: true };
  return { version: state.version, hosts: state.hosts, projects: state.projects, tasks: state.tasks,
    workspaces: state.workspaces.map((item: ProjectWorkspace) => item.id === key ? updated : item),
    selectedTaskId: state.selectedTaskId, setupDraft: state.setupDraft, projectNavigation: state.projectNavigation };
}
