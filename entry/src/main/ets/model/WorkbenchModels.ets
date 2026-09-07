import { HostProfile } from './HostProfile';

/** Historical identities remain readable; new sessions always use the built-in agent. */
export type StoredAgentIdentity = 'pi' | 'Codex' | 'Claude Code' | 'OpenCode';
export const BUILT_IN_AGENT: StoredAgentIdentity = 'pi';
export type TaskStatus = 'idle' | 'running' | 'waiting' | 'completed';
export type ToolKind = 'terminal' | 'diff' | 'git' | 'tree' | 'file';

export interface ChatMessage {
  id: string;
  role: 'user' | 'assistant' | 'system';
  text: string;
  time: string;
}

export interface ProjectLocation {
  id: string;
  hostId: string;
  directory: string;
  label: string;
}

export interface ProjectProfile {
  id: string;
  name: string;
  isDemo: boolean;
  locations: ProjectLocation[];
  defaultLocationId: string;
}

export interface TaskSession {
  id: string;
  title: string;
  hostId: string;
  project: string;
  projectId: string;
  locationId: string;
  directory: string;
  agent: StoredAgentIdentity;
  status: TaskStatus;
  draft: string;
  messages: ChatMessage[];
  approval: 'none' | 'pending' | 'allowed' | 'rejected';
  reviewed: boolean;
}

export interface ToolSession {
  id: string;
  kind: ToolKind;
  label: string;
  input: string;
  output: string;
  filePath: string;
}

export const TERMINAL_GROUP_ID: string = 'terminal-group';

export interface ToolRailEntry {
  id: string;
  kind: ToolKind;
  label: string;
}

export interface ProjectWorkspace {
  id: string;
  hostId: string;
  directory: string;
  tabs: ToolSession[];
  activeTabId: string;
  activeTerminalId?: string;
}

export interface PersistedWorkbench {
  version: number;
  hosts: HostProfile[];
  projects: ProjectProfile[];
  tasks: TaskSession[];
  workspaces: ProjectWorkspace[];
  selectedTaskId: string;
}

let nextId: number = 0;

function makeId(prefix: string): string {
  nextId += 1;
  return `${prefix}-${Date.now()}-${nextId}`;
}

export function emptyWorkbench(): PersistedWorkbench {
  return { version: 2, hosts: [], projects: [], tasks: [], workspaces: [], selectedTaskId: '' };
}

export function workspaceKey(hostId: string, directory: string): string {
  return `${encodeURIComponent(hostId)}:${encodeURIComponent(directory.trim())}`;
}

export function newTask(host: HostProfile, title: string, project: string,
  directory: string): TaskSession {
  return {
    id: makeId('task'),
    title: title.trim() || '新任务',
    hostId: host.id,
    project: project.trim() || '远程项目',
    projectId: '', locationId: '',
    directory: directory.trim(),
    agent: BUILT_IN_AGENT,
    status: 'idle',
    draft: '',
    messages: [],
    approval: 'none',
    reviewed: false
  };
}

export function normalizeDirectory(directory: string): string {
  const value: string = directory.trim();
  if (value === '/') return '/';
  if (/^~\/+$/.test(value)) return '~/';
  return value.replace(/\/+$/, '');
}

export function newProject(name: string, isDemo: boolean): ProjectProfile {
  return { id: makeId('project'), name: name.trim() || '新项目', isDemo: isDemo,
    locations: [], defaultLocationId: '' };
}

export function bindProjectLocation(project: ProjectProfile, host: HostProfile,
  directory: string, label: string = ''): ProjectProfile {
  const path: string = normalizeDirectory(directory);
  if (!/^(\/|~\/)/.test(path) || /[\r\n\0]/.test(path)) throw new Error('目录请使用绝对路径或 ~/ 开头的路径');
  if (project.isDemo !== (host.isDemo === true)) throw new Error('示例项目只能绑定示例连接');
  if (project.locations.some((location: ProjectLocation) => location.hostId === host.id && location.directory === path)) {
    return project;
  }
  const location: ProjectLocation = { id: makeId('location'), hostId: host.id, directory: path,
    label: label.trim() || path.split('/').filter((part: string) => part.length > 0).pop() || '/' };
  return { id: project.id, name: project.name, isDemo: project.isDemo,
    locations: project.locations.concat([location]), defaultLocationId: project.defaultLocationId || location.id };
}

export function newProjectTask(project: ProjectProfile, location: ProjectLocation,
  host: HostProfile, title: string): TaskSession {
  if (!project.locations.some((item: ProjectLocation) => item.id === location.id &&
    item.hostId === location.hostId && item.directory === location.directory) ||
    location.hostId !== host.id || project.isDemo !== (host.isDemo === true)) {
    throw new Error('运行位置不属于当前项目');
  }
  const task: TaskSession = newTask(host, title, project.name, location.directory);
  task.projectId = project.id; task.locationId = location.id;
  return task;
}

/** Upgrade name-only projects without changing task or terminal identities. */
export function migrateProjects(state: PersistedWorkbench): PersistedWorkbench {
  if (state.version !== 1) return state;
  const projects: ProjectProfile[] = [];
  state.tasks.forEach((task: TaskSession) => {
    const host: HostProfile | undefined = state.hosts.find((item: HostProfile) => item.id === task.hostId);
    if (!host) return;
    const name: string = task.project.trim() || '远程项目';
    let project: ProjectProfile | undefined = projects.find((item: ProjectProfile) =>
      item.name === name && item.isDemo === (host.isDemo === true));
    if (!project) {
      project = newProject(name, host.isDemo === true);
      project.id = 'project-legacy-' + (host.isDemo === true ? 'demo-' : 'real-') + encodeURIComponent(name);
      projects.push(project);
    }
    // Preserve historical paths exactly so workspace keys and terminal history keep matching.
    let location: ProjectLocation | undefined = project.locations.find((item: ProjectLocation) =>
      item.hostId === task.hostId && item.directory === task.directory);
    if (!location) {
      location = { id: 'location-' + workspaceKey(task.hostId, task.directory),
        hostId: task.hostId, directory: task.directory, label: task.directory.split('/').pop() || '/' };
      project.locations.push(location);
      if (!project.defaultLocationId) project.defaultLocationId = location.id;
    }
    task.project = name; task.projectId = project.id; task.locationId = location.id;
  });
  return { version: 2, hosts: state.hosts, projects: projects, tasks: state.tasks,
    workspaces: state.workspaces, selectedTaskId: state.selectedTaskId };
}

function toolLabel(kind: ToolKind): string {
  if (kind === 'diff') {
    return '改动';
  }
  if (kind === 'git') {
    return 'Git 图';
  }
  if (kind === 'tree') {
    return '文件树';
  }
  return '文件';
}

/** The rail has one terminal group; concrete sessions retain their own IDs and data. */
export function toolRailEntries(workspace: ProjectWorkspace): ToolRailEntry[] {
  const entries: ToolRailEntry[] = [{ id: TERMINAL_GROUP_ID, kind: 'terminal', label: '终端' }];
  workspace.tabs.forEach((tab: ToolSession) => {
    if (tab.kind !== 'terminal') entries.push({ id: tab.id, kind: tab.kind, label: tab.label });
  });
  return entries;
}

export function rememberedTerminalId(workspace: ProjectWorkspace): string {
  const active = workspace.tabs.find((tab: ToolSession) => tab.id === workspace.activeTabId && tab.kind === 'terminal');
  const remembered = workspace.tabs.find((tab: ToolSession) => tab.id === workspace.activeTerminalId && tab.kind === 'terminal');
  return active?.id ?? remembered?.id ?? workspace.tabs.find((tab: ToolSession) => tab.kind === 'terminal')?.id ?? '';
}

export function activateTool(workspace: ProjectWorkspace, id: string): ProjectWorkspace {
  if (id !== TERMINAL_GROUP_ID && !workspace.tabs.some((tab: ToolSession) => tab.id === id)) return workspace;
  const terminalId = rememberedTerminalId(workspace);
  const selectedId = id === TERMINAL_GROUP_ID ? (terminalId || TERMINAL_GROUP_ID) : id;
  const selected = workspace.tabs.find((tab: ToolSession) => tab.id === selectedId);
  return { id: workspace.id, hostId: workspace.hostId, directory: workspace.directory,
    tabs: workspace.tabs.slice(), activeTabId: selectedId,
    activeTerminalId: selected?.kind === 'terminal' ? selected.id : terminalId };
}

export function removeTool(workspace: ProjectWorkspace, id: string): ProjectWorkspace {
  const removed = workspace.tabs.find((tab: ToolSession) => tab.id === id);
  if (!removed) return workspace;
  const tabs = workspace.tabs.filter((tab: ToolSession) => tab.id !== id);
  const terminals = workspace.tabs.filter((tab: ToolSession) => tab.kind === 'terminal');
  const remaining = terminals.filter((tab: ToolSession) => tab.id !== id);
  const index = terminals.findIndex((tab: ToolSession) => tab.id === id);
  let terminalId = rememberedTerminalId(workspace);
  if (terminalId === id) terminalId = remaining[Math.min(Math.max(index, 0), remaining.length - 1)]?.id ?? '';
  let selectedId = workspace.activeTabId;
  if (selectedId === id) {
    if (removed.kind === 'terminal') selectedId = terminalId || TERMINAL_GROUP_ID;
    else {
      const oldIndex = workspace.tabs.findIndex((tab: ToolSession) => tab.id === id);
      selectedId = tabs[Math.min(oldIndex, tabs.length - 1)]?.id ?? TERMINAL_GROUP_ID;
    }
  }
  const result: ProjectWorkspace = { id: workspace.id, hostId: workspace.hostId, directory: workspace.directory,
    tabs: tabs, activeTabId: selectedId, activeTerminalId: terminalId };
  return activateTool(result, selectedId);
}

export function addTool(workspace: ProjectWorkspace, kind: ToolKind): ProjectWorkspace {
  const tabs: ToolSession[] = workspace.tabs.slice();
  if (kind !== 'terminal') {
    const existing: ToolSession | undefined = tabs.find((tab: ToolSession) => tab.kind === kind);
    if (existing) {
      return activateTool(workspace, existing.id);
    }
  }
  let terminalNumber: number = 1;
  tabs.forEach((tab: ToolSession) => {
    if (tab.kind === 'terminal') {
      const labelNumber: number = Number(tab.label.replace('终端 ', ''));
      if (Number.isFinite(labelNumber)) {
        terminalNumber = Math.max(terminalNumber, labelNumber + 1);
      }
    }
  });
  const tool: ToolSession = {
    id: makeId('tool'), kind: kind,
    label: kind === 'terminal' ? `终端 ${terminalNumber}` : toolLabel(kind),
    input: '', output: '', filePath: ''
  };
  tabs.push(tool);
  return {
    id: workspace.id, hostId: workspace.hostId, directory: workspace.directory,
    tabs: tabs, activeTabId: tool.id,
    activeTerminalId: kind === 'terminal' ? tool.id : rememberedTerminalId(workspace)
  };
}

export function newWorkspace(hostId: string, directory: string): ProjectWorkspace {
  const workspace: ProjectWorkspace = {
    id: workspaceKey(hostId, directory), hostId: hostId,
    directory: directory.trim(), tabs: [], activeTabId: ''
  };
  return addTool(workspace, 'terminal');
}

/** Returns local sample output only. It never opens SSH or executes a command. */
export function runDemoCommand(command: string, directory: string): string {
  const value: string = command.trim();
  if (value === 'clear') {
    return '';
  }
  if (value === 'pwd') {
    return directory;
  }
  if (value === 'git status' || value === 'git status --short') {
    return ' M src/auth/callback.ts\n A tests/auth-redirect.test.ts';
  }
  if (value === 'npm test' || value === 'npm test -- auth-redirect') {
    return '演示输出 · auth-redirect\n✓ 登录后恢复来源页面\n✓ 拦截站外重定向\n\n2 tests passed（示例，未在远程执行）';
  }
  if (value === 'ls' || value === 'ls -la') {
    return 'src/   tests/   package.json   README.md';
  }
  if (value === 'git log' || value === 'git log --oneline') {
    return 'a87bc92 fix: restore login redirect\n613ad04 test: add auth callback coverage\nf205b8e feat: add sign-in flow';
  }
  if (value === 'whoami') {
    return 'hanbing（演示）';
  }
  return '当前为演示终端，命令未执行。可输入 pwd、ls、git status 或 npm test 查看示例输出。';
}

export function demoWorkbench(): PersistedWorkbench {
  const host: HostProfile = {
    id: 'demo-mac-mini', name: 'mac-mini', hostname: 'mac-mini.local',
    port: 22, username: 'hanbing', authentication: 'privateKey', isDemo: true
  };
  const directory: string = '~/projects/nervlet-web';
  const authTask: TaskSession = newTask(host, '修复登录后的重定向', 'Nervlet Web', directory);
  authTask.id = 'demo-auth';
  authTask.status = 'waiting';
  authTask.approval = 'pending';
  authTask.messages = [
    {
      id: 'demo-auth-user', role: 'user', time: '10:24',
      text: '登录成功后总是跳回首页，帮我修复，让用户回到登录前访问的页面。'
    },
    {
      id: 'demo-auth-assistant', role: 'assistant', time: '10:25',
      text: '已定位到登录回调丢失了来源路径。我调整了重定向逻辑，并补充了站内路径校验和回归测试。\n\n接下来运行测试，确认登录后能回到原页面。'
    }
  ];
  const secondTask: TaskSession = newTask(host, '梳理项目结构', 'Nervlet Web', directory);
  secondTask.id = 'demo-structure';
  secondTask.status = 'completed';
  secondTask.messages = [
    { id: 'demo-structure-user', role: 'user', time: '09:40', text: '帮我看看这个项目的目录结构。' },
    {
      id: 'demo-structure-assistant', role: 'assistant', time: '09:41',
      text: 'src/auth 负责登录流程，src/pages 存放页面，tests 存放回归测试。你可以打开文件树继续浏览。'
    }
  ];
  let workspace: ProjectWorkspace = {
    id: workspaceKey(host.id, directory), hostId: host.id, directory: directory,
    tabs: [], activeTabId: ''
  };
  workspace = addTool(workspace, 'diff');
  workspace = addTool(workspace, 'terminal');
  workspace = addTool(workspace, 'terminal');
  workspace = addTool(workspace, 'git');
  workspace = addTool(workspace, 'tree');
  workspace.tabs.forEach((tab: ToolSession) => {
    if (tab.kind === 'terminal') {
      tab.output = `演示终端 · hanbing@mac-mini\n${directory}\n\n$ git status --short\n${runDemoCommand('git status --short', directory)}\n\n工作区已就绪（本地演示）。`;
    }
  });
  workspace.activeTabId = workspace.tabs[0].id;
  return migrateProjects({
    version: 1, hosts: [host], projects: [], tasks: [authTask, secondTask],
    workspaces: [workspace], selectedTaskId: authTask.id
  });
}
