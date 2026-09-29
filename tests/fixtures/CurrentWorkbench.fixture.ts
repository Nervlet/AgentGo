import { newProject, bindProjectLocation, newProjectTask, addTool, workspaceKey, CURRENT_WORKBENCH_VERSION,
  PersistedWorkbench, ProjectWorkspace } from '../../entry/src/main/ets/core/workspace/WorkbenchModels';
import { HostProfile } from '../../entry/src/main/ets/core/ssh/HostProfile';

/** Deterministic current-schema data for persistence tests; no simulated command runner. */
export function currentWorkbench(): PersistedWorkbench {
  const host: HostProfile = { id: 'mac-mini', name: 'mac-mini', hostname: 'mac-mini.local',
    port: 22, username: 'dev', authentication: 'privateKey', credentialId: 'saved-ssh-key' };
  const directory = '~/projects/nervlet-web';
  let project = newProject('Nervlet Web'); project.id = 'project-web';
  project = bindProjectLocation(project, host, directory);
  project.locations[0].id = 'location-web'; project.defaultLocationId = 'location-web';
  const first = newProjectTask(project, project.locations[0], host, '修复登录后的重定向');
  first.id = 'task-auth'; first.status = 'waiting';
  first.messages = [
    { id: 'auth-user', role: 'user', time: '10:24', text: '登录成功后回到登录前访问的页面。' },
    { id: 'auth-assistant', role: 'assistant', time: '10:25', text: '登录回调需要保留来源路径，并校验站内跳转地址。', status: 'completed', content: [{ type: 'text', text: '登录回调需要保留来源路径，并校验站内跳转地址。' }] }
  ];
  const second = newProjectTask(project, project.locations[0], host, '梳理项目结构');
  second.id = 'task-structure'; second.status = 'completed';
  second.messages = [
    { id: 'structure-user', role: 'user', time: '09:40', text: '这个项目的目录结构如何组织？' },
    { id: 'structure-assistant', role: 'assistant', time: '09:41', text: '认证逻辑和页面分别放在不同目录。', status: 'completed', content: [{ type: 'text', text: '认证逻辑和页面分别放在不同目录。' }] }
  ];
  let workspace: ProjectWorkspace = { id: workspaceKey(host.id, directory), hostId: host.id, directory,
    tabs: [], activeTabId: '' };
  workspace = addTool(workspace, 'diff'); workspace = addTool(workspace, 'terminal');
  workspace = addTool(workspace, 'terminal'); workspace = addTool(workspace, 'git'); workspace = addTool(workspace, 'tree');
  workspace.activeTabId = workspace.tabs[0].id;
  return { version: CURRENT_WORKBENCH_VERSION, hosts: [host], projects: [project], tasks: [first, second],
    workspaces: [workspace], selectedTaskId: first.id };
}
