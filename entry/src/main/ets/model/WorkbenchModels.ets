import { SetupDraft } from './Onboarding';
import { HostProfile } from './HostProfile';

/** Historical identities remain readable; new sessions always use the built-in agent. */
export type StoredAgentIdentity = 'pi' | 'Codex' | 'Claude Code' | 'OpenCode';
export const BUILT_IN_AGENT: StoredAgentIdentity = 'pi';
export const CURRENT_WORKBENCH_VERSION: number = 4;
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
  retired?: boolean;
}

export interface ProjectProfile {
  id: string;
  name: string;
  isDemo: boolean;
  /** Legacy storage shape retained for history; version 4 allows at most one binding. */
  locations: ProjectLocation[];
  defaultLocationId: string;
  archived?: boolean;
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
  archived?: boolean;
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
  toolsVisible?: boolean;
}

export interface ProjectNavigationState {
  collapsedHostIds: string[];
  collapsedProjectIds: string[];
}

export interface PersistedWorkbench {
  projectNavigation?: ProjectNavigationState;
  setupDraft?: SetupDraft;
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
  return { version: CURRENT_WORKBENCH_VERSION, hosts: [], projects: [], tasks: [], workspaces: [], selectedTaskId: '' };
}

export function workspaceKey(hostId: string, directory: string): string {
  return `${encodeURIComponent(hostId)}:${encodeURIComponent(directory.trim())}`;
}

export function newTask(host: HostProfile, title: string, project: string,
  directory: string): TaskSession {
  if (host.removed === true) throw new Error('连接已删除，请在可用连接上新建项目');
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

export function activeProjectLocations(project: ProjectProfile): ProjectLocation[] {
  return project.locations.filter((location: ProjectLocation) => location.retired !== true);
}

function projectWithLocations(project: ProjectProfile, locations: ProjectLocation[], preferred: string): ProjectProfile {
  const active = locations.filter((location: ProjectLocation) => location.retired !== true);
  return { id: project.id, name: project.name, isDemo: project.isDemo, archived: project.archived,
    locations, defaultLocationId: active.some((location: ProjectLocation) => location.id === preferred) ?
      preferred : (active[0]?.id ?? '') };
}

function locationPath(project: ProjectProfile, host: HostProfile, directory: string): string {
  const path = normalizeDirectory(directory);
  if (!/^(\/|~\/)/.test(path) || /[\r\n\0]/.test(path)) throw new Error('目录请使用绝对路径或 ~/ 开头的路径');
  if (host.removed === true) throw new Error('连接已删除，请选择可用连接');
  if (project.isDemo !== (host.isDemo === true)) throw new Error('示例项目只能绑定示例连接');
  return path;
}

export function bindProjectLocation(project: ProjectProfile, host: HostProfile,
  directory: string, label: string = ''): ProjectProfile {
  const path = locationPath(project, host, directory);
  const existing = project.locations.find((location: ProjectLocation) => location.hostId === host.id && location.directory === path);
  if (existing && existing.retired !== true) return project;
  if (project.locations.length > 0 && !existing) throw new Error('一个项目只能绑定一台机器的一个目录，请新建项目');
  const location: ProjectLocation = { id: existing?.id ?? makeId('location'), hostId: host.id, directory: path,
    label: label.trim() || existing?.label || path.split('/').filter((part: string) => part.length > 0).pop() || '/' };
  const locations = existing ? project.locations.map((item: ProjectLocation) => item.id === existing.id ? location : item) :
    project.locations.concat([location]);
  return projectWithLocations(project, locations, project.defaultLocationId || location.id);
}

/** A saved project keeps its execution address; a different checkout is a new project. */
export function replaceProjectLocation(project: ProjectProfile, locationId: string, host: HostProfile,
  directory: string, label: string): ProjectProfile {
  const original = project.locations.find((location: ProjectLocation) => location.id === locationId);
  if (!original) throw new Error('项目目录已不存在');
  const path = locationPath(project, host, directory);
  if (original.hostId !== host.id || original.directory !== path)
    throw new Error('更换机器或目录请新建项目，已有会话继续使用原来的环境');
  const updated: ProjectLocation = { id: original.id, hostId: original.hostId, directory: original.directory,
    label: label.trim() || original.label, retired: original.retired };
  return projectWithLocations(project, project.locations.map((item: ProjectLocation) => item.id === locationId ? updated : item),
    project.defaultLocationId);
}

export function retireProjectLocation(project: ProjectProfile, locationId: string): ProjectProfile {
  const original = project.locations.find((location: ProjectLocation) => location.id === locationId);
  if (!original || original.retired === true) return project;
  const locations = project.locations.map((item: ProjectLocation): ProjectLocation => item.id === locationId ?
    { id: item.id, hostId: item.hostId, directory: item.directory, label: item.label, retired: true } : item);
  return projectWithLocations(project, locations, project.defaultLocationId);
}

export function newProjectTask(project: ProjectProfile, location: ProjectLocation,
  host: HostProfile, title: string): TaskSession {
  if (project.archived === true || location.retired === true || host.removed === true) throw new Error('项目连接不可用，请检查 SSH 连接');
  if (project.locations.length !== 1 || !project.locations.some((item: ProjectLocation) => item.retired !== true && item.id === location.id &&
    item.hostId === location.hostId && item.directory === location.directory) ||
    location.hostId !== host.id || project.isDemo !== (host.isDemo === true)) {
    throw new Error('会话的机器或目录与项目不一致');
  }
  const task: TaskSession = newTask(host, title, project.name, location.directory);
  task.projectId = project.id; task.locationId = location.id;
  return task;
}

function copyTaskForMigration(task: TaskSession): TaskSession {
  return { id: task.id, title: task.title, hostId: task.hostId, project: task.project, projectId: task.projectId,
    locationId: task.locationId, directory: task.directory, agent: task.agent, status: task.status, draft: task.draft,
    messages: task.messages, approval: task.approval, reviewed: task.reviewed, archived: task.archived };
}

/** Upgrade name-only projects without changing task or terminal identities. */
function migrateLegacyProjects(state: PersistedWorkbench): PersistedWorkbench {
  if (state.version !== 1) {
    if (state.version !== 2) return state;
    return { version: 3, hosts: state.hosts, projects: state.projects, tasks: state.tasks,
      workspaces: state.workspaces, selectedTaskId: state.selectedTaskId, setupDraft: state.setupDraft, projectNavigation: state.projectNavigation };
  }
  const projects: ProjectProfile[] = [];
  const tasks: TaskSession[] = state.tasks.map((task: TaskSession): TaskSession => copyTaskForMigration(task));
  tasks.forEach((task: TaskSession) => {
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
  return { version: 3, hosts: state.hosts, projects: projects, tasks: tasks,
    workspaces: state.workspaces, selectedTaskId: state.selectedTaskId, setupDraft: state.setupDraft, projectNavigation: state.projectNavigation };
}

/** Split legacy groups without moving any task, Agent session or terminal to a different address. */
export function migrateProjects(state: PersistedWorkbench): PersistedWorkbench {
  if (state.version === CURRENT_WORKBENCH_VERSION) return state;
  const legacy = migrateLegacyProjects(state);
  const projects: ProjectProfile[] = [];
  const tasks: TaskSession[] = legacy.tasks.map((task: TaskSession): TaskSession => copyTaskForMigration(task));
  const ids: Set<string> = new Set<string>(legacy.projects.map((project: ProjectProfile) => project.id));
  const names: Set<string> = new Set<string>(legacy.projects.map((project: ProjectProfile) => project.name));
  legacy.projects.forEach((project: ProjectProfile) => {
    if (project.locations.length <= 1) { projects.push(project); return; }
    const keepId = project.defaultLocationId || project.locations[0].id;
    project.locations.forEach((location: ProjectLocation) => {
      let id = project.id;
      if (location.id !== keepId) {
        const baseId = project.id + '-location-' + encodeURIComponent(location.id);
        id = baseId;
        let suffix: number = 2;
        while (ids.has(id)) { id = baseId + '-' + suffix.toString(); suffix += 1; }
        ids.add(id);
      }
      const host = legacy.hosts.find((item: HostProfile) => item.id === location.hostId);
      const sameHost = project.locations.filter((item: ProjectLocation) => item.hostId === location.hostId).length > 1;
      const directory = location.directory.split('/').filter((part: string) => part.length > 0).pop() || '/';
      const baseName = project.name + ' · ' + (host?.name || location.hostId) + (sameHost ? ' · ' + directory : '');
      let name = baseName;
      let suffix: number = 2;
      while (names.has(name)) { name = baseName + ' (' + suffix.toString() + ')'; suffix += 1; }
      names.add(name);
      projects.push({ id, name, isDemo: project.isDemo, archived: project.archived,
        locations: [{ id: location.id, hostId: location.hostId, directory: location.directory, label: location.label, retired: location.retired }], defaultLocationId: location.retired === true ? '' : location.id });
      tasks.forEach((task: TaskSession) => {
        if (task.projectId === project.id && task.locationId === location.id) { task.projectId = id; task.project = name; }
      });
    });
  });
  return { version: CURRENT_WORKBENCH_VERSION, hosts: legacy.hosts, projects, tasks,
    workspaces: legacy.workspaces, selectedTaskId: legacy.selectedTaskId, setupDraft: legacy.setupDraft, projectNavigation: legacy.projectNavigation };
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

/** Permanent tool destinations are independent of the sessions opened inside them. */
export function toolRailEntries(): ToolRailEntry[] {
  return [
    { id: TERMINAL_GROUP_ID, kind: 'terminal', label: '终端' },
    { id: 'git-group', kind: 'git', label: 'Git 图' },
    { id: 'diff-group', kind: 'diff', label: 'Diff' },
    { id: 'tree-group', kind: 'tree', label: '文件浏览' }
  ];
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
    toolsVisible: workspace.toolsVisible, activeTerminalId: selected?.kind === 'terminal' ? selected.id : terminalId };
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
    tabs: tabs, activeTabId: selectedId, activeTerminalId: terminalId, toolsVisible: workspace.toolsVisible };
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
    toolsVisible: workspace.toolsVisible, activeTerminalId: kind === 'terminal' ? tool.id : rememberedTerminalId(workspace)
  };
}

export function newWorkspace(hostId: string, directory: string): ProjectWorkspace {
  const workspace: ProjectWorkspace = {
    id: workspaceKey(hostId, directory), hostId: hostId,
    directory: directory.trim(), tabs: [], activeTabId: ''
  };
  return addTool(workspace, 'terminal');
}
