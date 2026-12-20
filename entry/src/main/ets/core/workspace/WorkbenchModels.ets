import { localized } from '../../shared/i18n/Localization';
import { TaskAttachment } from './TaskAttachment';
import { SetupDraft } from './Onboarding';
import { HostProfile } from '../ssh/HostProfile';
import { AgentContentBlock, AgentMessageStatus, AgentImageInput, AgentTurnChanges, AgentWorkspace } from '../agent/AgentProtocol';

export const CURRENT_WORKBENCH_VERSION: number = 5;
export type TaskStatus = 'idle' | 'running' | 'waiting' | 'completed';
export type ToolKind = 'terminal' | 'diff' | 'git' | 'tree' | 'ports' | 'browser' | 'side-chat';

export interface ChatMessage {
  turnChanges?: AgentTurnChanges;
  id: string;
  role: 'user' | 'assistant';
  text: string;
  time: string;
  runId?: string;
  piEntryId?: string;
  images?: AgentImageInput[];
  content?: AgentContentBlock[];
  status?: AgentMessageStatus;
  error?: string;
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
  /** A project owns one execution address, including a retired address retained with its history. */
  locations: ProjectLocation[];
  defaultLocationId: string;
}

/** Saved before destructive work, so an interrupted deletion can only be continued. */
export interface TaskDeletion {
  stage: 'remote_pending' | 'local_pending';
  hostname?: string;
  port?: number;
  username?: string;
}

export function copyTaskDeletion(value?: TaskDeletion): TaskDeletion | undefined {
  return value ? { stage: value.stage, hostname: value.hostname, port: value.port, username: value.username } : undefined;
}

/** The original input retained during an in-place edit preview. */
export interface TaskForkDraft {
  editing?: boolean;
  entryId?: string;
  messageId: string;
  sourceLabel: string;
  originalDraft: string;
  originalAttachments?: TaskAttachment[];
  targetTaskId?: string;
}

/** Retained until the remote pi branch has been confirmed, including across a lost reply. */
export interface TaskForkOrigin {
  sourceTaskId: string;
  messageId: string;
  contextReady: boolean;
}

export function copyTaskForkDraft(value?: TaskForkDraft, restore: boolean = false): TaskForkDraft | undefined {
  return value ? { editing: value.editing, entryId: value.entryId, messageId: value.messageId, sourceLabel: value.sourceLabel, originalDraft: value.originalDraft,
    originalAttachments: value.originalAttachments?.map((file: TaskAttachment): TaskAttachment => {
      const interrupted = restore && file.status === 'uploading';
      return { id: file.id, name: file.name, size: file.size, transferred: file.transferred, target: file.target,
        status: interrupted ? 'error' : file.status, remotePath: file.remotePath, mimeType: file.mimeType, localPath: file.localPath,
        error: interrupted ? localized($r('app.string.workspace_upload_interrupted_tap_to_retry')) : file.error };
    }),
    targetTaskId: value.targetTaskId } : undefined;
}

export function copyTaskForkOrigin(value?: TaskForkOrigin): TaskForkOrigin | undefined {
  return value ? { sourceTaskId: value.sourceTaskId, messageId: value.messageId, contextReady: value.contextReady } : undefined;
}

export interface TaskSession {
  /** Logical project address is retained when directory becomes a session-owned checkout. */
  projectDirectory?: string;
  workspace?: AgentWorkspace;
  /** Global sessions own no execution address. */
  scope: 'global' | 'project';
  id: string;
  title: string;
  titleSource: 'placeholder' | 'fallback' | 'auto' | 'manual';
  titleRevision: number;
  hostId: string;
  project: string;
  projectId: string;
  locationId: string;
  directory: string;
  agent: 'pi';
  status: TaskStatus;
  draft: string;
  attachments?: TaskAttachment[];
  forkDraft?: TaskForkDraft;
  forkOrigin?: TaskForkOrigin;
  messages: ChatMessage[];
  /** Remote history exists even when this device has not loaded the transcript yet. */
  remoteHistory?: boolean;
  reviewed: boolean;
  /** Finished answer awaiting display or explicitly marked unread in the sidebar. */
  unreadReplyId?: string;
  /** Last observed active run; distinguishes a newly finished answer from compaction of old history. */
  agentRunId?: string;
  /** Monotonic local order of explicit successful sends, never of background output or visits. */
  lastSentOrder?: number;
  /** Start (or first observation) of the most recently observed run; frozen across stream updates. */
  agentRunStartedAt?: number;
  /** Timestamp of the newest projected message; recent shortcuts list newest conversations first. */
  lastMessageAt?: number;
  archived?: boolean;
  deletion?: TaskDeletion;
  pinned?: boolean;
}

export interface ToolSession {
  id: string;
  kind: ToolKind;
  label: string;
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

export const MAX_RECENT_SESSIONS: number = 8;

export interface ProjectNavigationState {
  /** Most recently used first; shortcuts only, never copies of the underlying sessions. */
  recentTaskIds?: string[];
  recentCollapsed?: boolean;
  collapsedHostIds: string[];
  collapsedProjectIds: string[];
  pinnedCollapsed?: boolean;
  remoteCollapsed?: boolean;
  globalCollapsed?: boolean;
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
  // Devices can create their first item in the same millisecond while offline.
  const entropy = Math.random().toString(36).slice(2) + Math.random().toString(36).slice(2);
  return `${prefix}-${Date.now()}-${nextId}-${entropy}`;
}

export function emptyWorkbench(): PersistedWorkbench {
  return { version: CURRENT_WORKBENCH_VERSION, hosts: [], projects: [], tasks: [], workspaces: [], selectedTaskId: '' };
}

export function workspaceKey(hostId: string, directory: string): string {
  return `${encodeURIComponent(hostId)}:${encodeURIComponent(hostId ? directory.trim() : "/workspace")}`;
}

export function newTask(host: HostProfile, title: string, project: string,
  directory: string): TaskSession {
  if (host.removed === true) throw new Error(localized($r('app.string.workspace_connection_deleted_create_a_project_on_an_available')));
  return {
    id: makeId('task'), scope: 'project',
    title: title.trim() || localized($r('app.string.workspace_new_task')),
    titleSource: !title.trim() || isDefaultTaskTitle(title.trim()) ? 'placeholder' : 'manual', titleRevision: 0,
    hostId: host.id,
    project: project.trim() || localized($r('app.string.workspace_remote_project')),
    projectId: '', locationId: '',
    directory: directory.trim(),
    agent: 'pi',
    status: 'idle',
    draft: '',
    messages: [],
    reviewed: false
  };
}

export function isGlobalTask(task: TaskSession | undefined): boolean { return task?.scope === 'global'; }

export function newGlobalTask(): TaskSession {
  return { id: makeId('global'), scope: 'global', title: localized($r('app.string.workspace_new_session')), titleSource: 'placeholder', titleRevision: 0, hostId: '', project: '', projectId: '',
    locationId: '', directory: '', agent: 'pi', status: 'idle', draft: '', messages: [], reviewed: false };
}

export function reusableGlobalDraft(tasks: TaskSession[], selectedTaskId: string = ''): TaskSession | undefined {
  const drafts = tasks.filter((task: TaskSession) => isGlobalTask(task) && !task.archived && isTaskDraft(task));
  return drafts.find((task: TaskSession) => task.id === selectedTaskId) ??
    drafts.find((task: TaskSession) => task.draft.trim().length > 0) ?? drafts[0];
}

/** Unsent input stays recoverable locally without becoming a conversation in the sidebar. */
export function isTaskDraft(task: TaskSession): boolean {
  if (task.scope === 'project' && task.remoteHistory === true) return false;
  // Even an empty first-message branch must remain visible and recoverable.
  if (task.forkOrigin) return false;
  return task.status === 'idle' && !task.messages.some((message: ChatMessage) =>
    message.role === 'user' || message.role === 'assistant');
}

/** Main sidebar and desktop cards share visibility and stable shortcut ordering. */
export function shortcutTaskVisible(task: TaskSession, projects: ProjectProfile[]): boolean {
  return !task.archived && !isTaskDraft(task) && (task.scope === 'global' ||
    projects.some((project: ProjectProfile) => project.id === task.projectId));
}
export function pinnedTaskSessions(projects: ProjectProfile[], tasks: TaskSession[]): TaskSession[] {
  return tasks.filter((task: TaskSession) => task.pinned === true && shortcutTaskVisible(task, projects));
}

/** Shortcuts list the newest conversations first; visits only fill the list, they never reorder it. */
export function recentTaskSessions(projects: ProjectProfile[], tasks: TaskSession[], ids: string[]): TaskSession[] {
  const result: TaskSession[] = [];
  ids.forEach((id: string): void => {
    const task = tasks.find((item: TaskSession) => item.id === id);
    if (task && shortcutTaskVisible(task, projects) && result.length < MAX_RECENT_SESSIONS &&
      !result.some((item: TaskSession) => item.id === id)) result.push(task);
  });
  const positions = new Map<string, number>();
  ids.forEach((id: string, index: number) => positions.set(id, index));
  return result.sort((left: TaskSession, right: TaskSession): number =>
    recentActivityAt(right) - recentActivityAt(left) || positions.get(left.id)! - positions.get(right.id)!);
}

/** Sessions synced before this field existed fall back to their last run start, then to visit order. */
function recentActivityAt(task: TaskSession): number {
  return task.lastMessageAt ?? (task.agentRunStartedAt ?? 0);
}

export function reusableProjectDraft(tasks: TaskSession[], project: ProjectProfile,
  location: ProjectLocation, selectedTaskId: string = ''): TaskSession | undefined {
  const drafts = tasks.filter((task: TaskSession) => !task.archived && !task.forkOrigin && isTaskDraft(task) &&
    task.projectId === project.id && task.locationId === location.id &&
    task.hostId === location.hostId && (task.projectDirectory ?? task.directory) === location.directory);
  return drafts.find((task: TaskSession) => task.id === selectedTaskId) ??
    drafts.find((task: TaskSession) => task.draft.trim().length > 0 || (task.attachments?.length ?? 0) > 0) ?? drafts[0];
}

export function normalizeDirectory(directory: string): string {
  const value: string = directory.trim();
  if (value === '/') return '/';
  if (/^~\/+$/.test(value)) return '~/';
  return value.replace(/\/+$/, '');
}

export function newProject(name: string): ProjectProfile {
  return { id: makeId('project'), name: name.trim() || localized($r('app.string.workspace_new_project')),
    locations: [], defaultLocationId: '' };
}

export function activeProjectLocations(project: ProjectProfile): ProjectLocation[] {
  return project.locations.filter((location: ProjectLocation) => location.retired !== true);
}

function locationPath(host: HostProfile, directory: string): string {
  const path = normalizeDirectory(directory);
  if (!/^(\/|~\/)/.test(path) || /[\r\n\0]/.test(path)) throw new Error(localized($r('app.string.workspace_use_an_absolute_directory_path_or_one_starting')));
  if (host.removed === true) throw new Error(localized($r('app.string.workspace_connection_deleted_select_an_available_connection')));
  return path;
}

export function bindProjectLocation(project: ProjectProfile, host: HostProfile,
  directory: string, label: string = ''): ProjectProfile {
  const path = locationPath(host, directory);
  const existing = project.locations.find((location: ProjectLocation) => location.hostId === host.id && location.directory === path);
  if (existing && existing.retired !== true) return project;
  if (project.locations.length > 0) throw new Error(localized($r('app.string.workspace_a_project_can_use_only_one_directory_on')));
  const location: ProjectLocation = { id: makeId('location'), hostId: host.id, directory: path,
    label: label.trim() || path.split('/').filter((part: string) => part.length > 0).pop() || '/' };
  return { id: project.id, name: project.name,
    locations: [location], defaultLocationId: location.id };
}

export function newProjectTask(project: ProjectProfile, location: ProjectLocation,
  host: HostProfile, title: string): TaskSession {
  if (location.retired === true || host.removed === true) throw new Error(localized($r('app.string.workspace_project_connection_unavailable_check_the_ssh_connection')));
  if (project.locations.length !== 1 || !project.locations.some((item: ProjectLocation) => item.retired !== true && item.id === location.id &&
    item.hostId === location.hostId && item.directory === location.directory) ||
    location.hostId !== host.id) {
    throw new Error(localized($r('app.string.workspace_the_session_host_or_directory_does_not_match')));
  }
  const task: TaskSession = newTask(host, title, project.name, location.directory);
  task.projectId = project.id; task.locationId = location.id;
  return task;
}

function toolLabel(kind: ToolKind): string {
  if (kind === 'browser') return localized($r('app.string.browser_title'));
  if (kind === 'side-chat') return localized($r('app.string.side_chat_title'));
  if (kind === 'ports') return localized($r('app.string.workspace_ports'));
  if (kind === 'diff') {
    return localized($r('app.string.workspace_changes'));
  }
  if (kind === 'git') {
    return localized($r('app.string.workspace_git_graph'));
  }
  if (kind === 'tree') {
    return localized($r('app.string.workspace_file_tree'));
  }
  return localized($r('app.string.workspace_files_2'));
}

/** Permanent tool destinations are independent of the sessions opened inside them. */
export function toolRailEntries(browser: boolean = false, remote: boolean = true): ToolRailEntry[] {
  const entries: ToolRailEntry[] = [
    { id: 'tree-group', kind: 'tree', label: localized($r('app.string.workspace_file_browser')) },
    { id: 'side-chat-group', kind: 'side-chat', label: toolLabel('side-chat') },
    { id: 'diff-group', kind: 'diff', label: localized($r('app.string.workspace_changes')) },
    { id: 'git-group', kind: 'git', label: localized($r('app.string.workspace_git_graph')) },
    { id: 'ports-group', kind: 'ports', label: localized($r('app.string.workspace_ports')) },
    { id: TERMINAL_GROUP_ID, kind: 'terminal', label: localized($r('app.string.workspace_terminal_2')) }
  ];
  if (browser) entries.push({ id: 'browser-group', kind: 'browser', label: toolLabel('browser') });
  return remote ? entries : entries.filter((entry: ToolRailEntry): boolean =>
    entry.kind === 'tree' || entry.kind === 'browser' || entry.kind === 'side-chat');
}

export function workbenchToolIcon(kind: ToolKind): string {
  if (kind === 'tree') return 'files';
  if (kind === 'browser') return 'globe';
  if (kind === 'terminal') return 'terminal-square';
  if (kind === 'git') return 'branch';
  if (kind === 'ports') return 'link';
  return kind === 'side-chat' ? 'messages' : kind;
}

/** The displayed tool and its launcher must resolve the same saved selection. */
export function activeWorkspaceTool(workspace: ProjectWorkspace): ToolSession | undefined {
  if (workspace.activeTabId === TERMINAL_GROUP_ID) return undefined;
  return workspace.tabs.find((tab: ToolSession) => tab.id === workspace.activeTabId) ?? workspace.tabs[0];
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
      const labelNumber: number = terminalSessionNumber(tab);
      if (Number.isFinite(labelNumber)) {
        terminalNumber = Math.max(terminalNumber, labelNumber + 1);
      }
    }
  });
  const tool: ToolSession = {
    id: makeId('tool'), kind: kind,
    label: kind === 'terminal' ? localized($r('app.string.workspace_terminal_number'), terminalNumber) : toolLabel(kind)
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
    directory: hostId ? directory.trim() : "/workspace", toolsVisible: hostId ? undefined : false, tabs: [], activeTabId: ''
  };
  return addTool(workspace, 'tree');
}

/** Default titles are metadata, not user content, and remain identifiable across language changes. */
export function isDefaultTaskTitle(title: string): boolean {
  return ['新会话', '新任务', 'SSH 终端', 'New session', 'New chat', 'New task', 'SSH terminal'].includes(title);
}

/** Compact tabs use the saved terminal number even after another session has ended. */
export function terminalSessionNumber(tab: ToolSession): number {
  return Number(/(\d+)$/.exec(tab.label)?.[1] ?? 'NaN');
}

/** Render generated tool labels in the current language without mutating stored workspace state. */
export function toolSessionLabel(tab: ToolSession): string {
  if (tab.kind !== 'terminal') return toolLabel(tab.kind);
  const number = terminalSessionNumber(tab);
  return Number.isFinite(number) ? localized($r('app.string.workspace_terminal_number'), number) : tab.label;
}

/** Only application placeholders change language; manual and generated titles remain intact. */
export function taskDisplayTitle(task: TaskSession): string {
  if (task.titleSource !== 'placeholder' && (task.titleSource || !isDefaultTaskTitle(task.title))) return task.title;
  if (task.title === 'SSH 终端' || task.title === 'SSH terminal') return localized($r('app.string.workspace_ssh_terminal'));
  if (task.title === '新任务' || task.title === 'New task') return localized($r('app.string.workspace_new_task'));
  return localized($r('app.string.workspace_new_session'));
}
