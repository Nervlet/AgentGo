import { localized } from '../../shared/i18n/Localization';
import { TaskAttachment, validAttachment, copyAttachment, MAX_ATTACHMENTS } from '../workspace/TaskAttachment';
import { cleanSetup } from '../workspace/Onboarding';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { HostProfile } from '../ssh/HostProfile';
import { validAgentContent, validAgentMessageStatus, copyAgentContent, validAgentImages, copyAgentImages } from '../agent/AgentState';
import { validAgentTurnChanges } from '../agent/AgentState';
import { validAgentWorkspace, copyAgentWorkspace } from '../agent/AgentWorkspace';
import {
  ChatMessage, ProjectNavigationState, PersistedWorkbench, ProjectWorkspace, ProjectProfile, ProjectLocation, TaskSession, TaskForkDraft, TaskForkOrigin, copyTaskForkDraft, copyTaskForkOrigin, ToolSession,
  emptyWorkbench, workspaceKey, TERMINAL_GROUP_ID, CURRENT_WORKBENCH_VERSION, MAX_RECENT_SESSIONS, TaskDeletion, copyTaskDeletion
} from '../workspace/WorkbenchModels';

const STORE_NAME: string = 'nervlet_workbench';
const STATE_KEY: string = 'workbench_v1';
const CHUNK_SIZE: number = 2000;
/** Consolidate existing project archive groups into their sessions when saving the unified state. */
interface SavedProjectArchiveGroup extends ProjectProfile { archived?: boolean; }
export type WorkbenchFailureKind = 'version' | 'read' | 'other';

export class WorkbenchLoadError extends Error {
  readonly workbenchFailure: WorkbenchFailureKind;
  constructor(kind: 'version' | 'read') {
    super(localized(kind === 'version' ? $r('app.string.app_this_workbench_data_version_is_no_longer_supported_existing_142') :
      $r('app.string.app_could_not_read_workbench_data_existing_records_are_preserved_148')));
    this.workbenchFailure = kind;
  }
}

interface ChunkManifest {
  format: 'chunks-v1';
  generation: string;
  count: number;
}

function validManifest(manifest: ChunkManifest): boolean {
  return !!manifest && manifest.format === 'chunks-v1' &&
    typeof manifest.generation === 'string' && /^\d+-\d+$/.test(manifest.generation) &&
    typeof manifest.count === 'number' && Number.isInteger(manifest.count) &&
    manifest.count > 0 && manifest.count <= 10000;
}

function chunkKey(manifest: ChunkManifest, index: number): string {
  return `${STATE_KEY}_${manifest.generation}_${index}`;
}

function splitSnapshot(value: string): string[] {
  const chunks: string[] = [];
  let offset: number = 0;
  while (offset < value.length) {
    let end: number = Math.min(value.length, offset + CHUNK_SIZE);
    const lastCode: number = value.charCodeAt(end - 1);
    // Keep UTF-16 surrogate pairs together when Preferences encodes to UTF-8.
    if (end < value.length && lastCode >= 0xD800 && lastCode <= 0xDBFF) {
      end -= 1;
    }
    chunks.push(value.slice(offset, end));
    offset = end;
  }
  return chunks;
}

async function readSnapshot(storage: preferences.Preferences): Promise<string> {
  const value: preferences.ValueType = await storage.get(STATE_KEY, '');
  if (typeof value !== 'string') throw new Error(localized($r('app.string.app_invalid_workbench_storage_format_143')));
  if (value.length === 0) return '';
  const manifest: ChunkManifest = JSON.parse(value) as ChunkManifest;
  if (!manifest || manifest.format !== 'chunks-v1') throw new WorkbenchLoadError('version');
  if (!validManifest(manifest)) {
    throw new Error(localized($r('app.string.app_incomplete_workbench_storage_index_144')));
  }
  const chunks: string[] = [];
  for (let index: number = 0; index < manifest.count; index += 1) {
    const chunk: preferences.ValueType = await storage.get(chunkKey(manifest, index), '');
    if (typeof chunk !== 'string' || chunk.length === 0 || chunk.length > CHUNK_SIZE) {
      throw new Error(localized($r('app.string.app_incomplete_workbench_history_145')));
    }
    chunks.push(chunk);
  }
  return chunks.join('');
}

function validHost(host: HostProfile): boolean {
  return !!host && typeof host.id === 'string' && host.id.length > 0 &&
    typeof host.name === 'string' && typeof host.hostname === 'string' &&
    typeof host.username === 'string' && typeof host.port === 'number' &&
    Number.isInteger(host.port) && host.port > 0 && host.port <= 65535 &&
    (host.authentication === 'password' || host.authentication === 'privateKey') &&
    (host.credentialId === undefined || (typeof host.credentialId === 'string' && host.credentialId.length <= 100)) &&
    (host.removed === undefined || typeof host.removed === 'boolean') &&
    (host.removed !== true || host.credentialId === undefined) &&
    (host.localEnvironment === undefined || (host.hostname === '127.0.0.1' && (host.localEnvironment === 'linux' ||
      (host.localEnvironment === 'hishell' && host.username === 'ohos' && host.authentication === 'privateKey'))));
}

function validMessage(message: ChatMessage): boolean {
  return !!message && typeof message.id === 'string' && message.id.length > 0 &&
    (message.role === 'user' || message.role === 'assistant') &&
    typeof message.text === 'string' && typeof message.time === 'string' &&
    (message.runId === undefined || typeof message.runId === 'string') &&
    (message.piEntryId === undefined || typeof message.piEntryId === 'string') &&
    validAgentTurnChanges(message.turnChanges) && validAgentImages(message.images) && validAgentContent(message.content) && validAgentMessageStatus(message.status) &&
    (message.role !== 'assistant' || (Array.isArray(message.content) && message.status !== undefined)) &&
    (message.error === undefined || typeof message.error === 'string');
}

function validForkDraft(value?: TaskForkDraft): boolean {
  if (value === undefined) return true;
  return !!value && typeof value.messageId === 'string' && value.messageId.length > 0 && value.messageId.length <= 220 &&
    (value.editing === undefined || typeof value.editing === 'boolean') &&
    (value.entryId === undefined || (typeof value.entryId === 'string' && value.entryId.length > 0 && value.entryId.length <= 160)) &&
    (!value.editing || (!!value.entryId && !value.targetTaskId)) &&
    typeof value.sourceLabel === 'string' && typeof value.originalDraft === 'string' &&
    (value.targetTaskId === undefined || (typeof value.targetTaskId === 'string' && /^[a-zA-Z0-9_-]{1,100}$/.test(value.targetTaskId))) &&
    (value.originalAttachments === undefined || (Array.isArray(value.originalAttachments) &&
      value.originalAttachments.length <= MAX_ATTACHMENTS && value.originalAttachments.every(validAttachment) &&
      uniqueIds(value.originalAttachments.map((file: TaskAttachment) => file.id))));
}

function validForkOrigin(value?: TaskForkOrigin): boolean {
  return value === undefined || (!!value && typeof value.sourceTaskId === 'string' &&
    /^[a-zA-Z0-9_-]{1,100}$/.test(value.sourceTaskId) && typeof value.messageId === 'string' &&
    value.messageId.length > 0 && value.messageId.length <= 220 && typeof value.contextReady === 'boolean');
}

function validTask(task: TaskSession, hosts: HostProfile[]): boolean {
  return !!task && typeof task.id === 'string' && task.id.length > 0 &&
    typeof task.title === 'string' && typeof task.hostId === 'string' &&
    ['placeholder', 'fallback', 'auto', 'manual'].includes(task.titleSource) &&
    Number.isSafeInteger(task.titleRevision) && task.titleRevision >= 0 &&
    (task.scope === 'global' ? task.hostId === '' && task.projectId === '' && task.locationId === '' &&
      task.project === '' && task.directory === '' && (!task.forkDraft || task.forkDraft.editing === true) && !task.forkOrigin && !(task.attachments?.length) :
      task.scope === 'project' && hosts.some((host: HostProfile) => host.id === task.hostId)) &&
    typeof task.project === 'string' && typeof task.directory === 'string' && validAgentWorkspace(task.workspace) &&
    (task.workspace ? task.scope === 'project' && typeof task.projectDirectory === 'string' && !!task.projectDirectory : task.projectDirectory === undefined) &&
    task.agent === 'pi' &&
    (task.status === 'idle' || task.status === 'running' || task.status === 'waiting' || task.status === 'completed') &&
    typeof task.draft === 'string' && validForkDraft(task.forkDraft) && validForkOrigin(task.forkOrigin) &&
    task.forkDraft?.targetTaskId !== task.id && task.forkOrigin?.sourceTaskId !== task.id && (task.attachments === undefined || (Array.isArray(task.attachments) &&
      task.attachments.length <= MAX_ATTACHMENTS && task.attachments.every(validAttachment) && uniqueIds(task.attachments.map((file: TaskAttachment) => file.id)))) && Array.isArray(task.messages) &&
    task.messages.every((message: ChatMessage) => validMessage(message)) &&
    typeof task.reviewed === 'boolean' &&
    (task.remoteHistory === undefined || (task.scope === 'project' && typeof task.remoteHistory === 'boolean')) &&
    (task.unreadReplyId === undefined || (typeof task.unreadReplyId === 'string' && task.unreadReplyId.length > 0 && task.unreadReplyId.length <= 512 &&
      ((task.scope !== 'global' && /^agent-pi-[A-Za-z0-9_-]{1,100}$/.test(task.unreadReplyId)) ||
        (task.scope === 'global' && /^agent-durable-entry-[1-9]\d*-\d+$/.test(task.unreadReplyId)) ||
        task.messages.some((message: ChatMessage) => message.id === task.unreadReplyId && message.role === 'assistant')))) &&
    (task.agentRunId === undefined || (typeof task.agentRunId === 'string' && task.agentRunId.length > 0 && task.agentRunId.length <= 512)) &&
    (task.lastSentOrder === undefined || (Number.isSafeInteger(task.lastSentOrder) && task.lastSentOrder > 0)) &&
    (task.agentRunStartedAt === undefined || (Number.isSafeInteger(task.agentRunStartedAt) && task.agentRunStartedAt > 0)) &&
    (task.lastMessageAt === undefined || (Number.isSafeInteger(task.lastMessageAt) && task.lastMessageAt > 0)) &&
    (task.archived === undefined || typeof task.archived === 'boolean') &&
    (task.deletion === undefined || (task.archived === true && validDeletion(task.deletion, task.scope === 'global'))) &&
    (task.pinned === undefined || typeof task.pinned === 'boolean');
}

function validDeletion(value: TaskDeletion, global: boolean): boolean {
  if (!value || !['remote_pending', 'local_pending'].includes(value.stage)) return false;
  const target = typeof value.hostname === 'string' && value.hostname.length > 0 && !/[\s\/\0]/.test(value.hostname) &&
    Number.isInteger(value.port) && value.port! >= 1 && value.port! <= 65535 &&
    typeof value.username === 'string' && value.username.length > 0 && !/[\s\0]/.test(value.username);
  const local = value.hostname === undefined && value.port === undefined && value.username === undefined;
  return global ? value.stage === 'local_pending' && local : (value.stage === 'remote_pending' ? target : (local || target));
}

function validTool(tool: ToolSession): boolean {
  return !!tool && typeof tool.id === 'string' && tool.id.length > 0 &&
    (tool.kind === 'terminal' || tool.kind === 'diff' || tool.kind === 'git' || tool.kind === 'tree' ||
      tool.kind === 'ports' || tool.kind === 'browser' || tool.kind === 'side-chat') &&
    typeof tool.label === 'string';
}

function validWorkspace(workspace: ProjectWorkspace, hosts: HostProfile[]): boolean {
  return !!workspace && typeof workspace.id === 'string' &&
    typeof workspace.hostId === 'string' && typeof workspace.directory === 'string' &&
    workspace.id === workspaceKey(workspace.hostId, workspace.directory) &&
    Array.isArray(workspace.tabs) && workspace.tabs.every((tool: ToolSession) => validTool(tool)) &&
    (workspace.hostId === '' ? workspace.directory === '/workspace' && workspace.tabs.every((tool: ToolSession) => tool.kind !== 'ports') : hosts.some((host: HostProfile) => host.id === workspace.hostId)) &&
    typeof workspace.activeTabId === 'string' &&
    (workspace.toolsVisible === undefined || typeof workspace.toolsVisible === 'boolean') &&
    (workspace.activeTabId === '' || workspace.activeTabId === TERMINAL_GROUP_ID ||
      workspace.tabs.some((tool: ToolSession) => tool.id === workspace.activeTabId)) &&
    (workspace.activeTerminalId === undefined || workspace.activeTerminalId === '' ||
      workspace.tabs.some((tool: ToolSession) => tool.id === workspace.activeTerminalId && tool.kind === 'terminal'));
}

function uniqueIds(ids: string[]): boolean {
  const seen: Set<string> = new Set<string>();
  for (let index: number = 0; index < ids.length; index += 1) {
    if (seen.has(ids[index])) {
      return false;
    }
    seen.add(ids[index]);
  }
  return true;
}

function validProject(project: ProjectProfile, hosts: HostProfile[]): boolean {
  return !!project && typeof project.id === 'string' && project.id.length > 0 &&
    typeof project.name === 'string' && project.name.trim().length > 0 &&
    ((project as SavedProjectArchiveGroup).archived === undefined || typeof (project as SavedProjectArchiveGroup).archived === 'boolean') &&
    Array.isArray(project.locations) &&
    project.locations.every((location: ProjectLocation) => !!location &&
      typeof location.id === 'string' && location.id.length > 0 &&
      typeof location.hostId === 'string' && typeof location.directory === 'string' &&
      typeof location.label === 'string' &&
      (location.retired === undefined || typeof location.retired === 'boolean') &&
      hosts.some((host: HostProfile) =>
        host.id === location.hostId &&
        (location.retired === true) === (host.removed === true))) &&
    uniqueIds(project.locations.map((location: ProjectLocation) => location.id)) &&
    uniqueIds(project.locations.map((location: ProjectLocation) => workspaceKey(location.hostId, location.directory))) &&
    typeof project.defaultLocationId === 'string' &&
    (project.locations.every((location: ProjectLocation) => location.retired === true) ? project.defaultLocationId === '' :
      project.locations.some((location: ProjectLocation) => location.retired !== true && location.id === project.defaultLocationId));
}

function validProjectBindings(state: PersistedWorkbench): boolean {
  return Array.isArray(state.projects) &&
    state.projects.every((project: ProjectProfile) => validProject(project, state.hosts) &&
      project.locations.length <= 1) &&
    uniqueIds(state.projects.map((project: ProjectProfile) => project.id)) &&
    state.tasks.every((task: TaskSession) => task.scope === 'global' || state.projects.some((project: ProjectProfile) =>
      project.id === task.projectId && project.name === task.project &&
      project.locations.some((location: ProjectLocation) => location.id === task.locationId &&
        location.hostId === task.hostId && location.directory === (task.projectDirectory ?? task.directory))));
}

function validProjectNavigation(value?: ProjectNavigationState): boolean {
  if (value === undefined) return true;
  return !!value && Array.isArray(value.collapsedHostIds) && Array.isArray(value.collapsedProjectIds) &&
    value.collapsedHostIds.every((id: string) => typeof id === 'string' && id.length > 0) &&
    value.collapsedProjectIds.every((id: string) => typeof id === 'string' && id.length > 0) &&
    uniqueIds(value.collapsedHostIds) && uniqueIds(value.collapsedProjectIds) &&
    (value.recentCollapsed === undefined || typeof value.recentCollapsed === 'boolean') &&
    (value.recentTaskIds === undefined || (Array.isArray(value.recentTaskIds) && value.recentTaskIds.length <= MAX_RECENT_SESSIONS &&
      value.recentTaskIds.filter((id: string) => typeof id === 'string' && id.length > 0).length === value.recentTaskIds.length &&
      uniqueIds(value.recentTaskIds))) &&
    (value.pinnedCollapsed === undefined || typeof value.pinnedCollapsed === 'boolean') &&
    (value.remoteCollapsed === undefined || typeof value.remoteCollapsed === 'boolean') &&
    (value.globalCollapsed === undefined || typeof value.globalCollapsed === 'boolean');
}

function copyProjectNavigation(value: ProjectNavigationState | undefined, tasks: TaskSession[]): ProjectNavigationState | undefined {
  return value ? { collapsedHostIds: value.collapsedHostIds.slice(), collapsedProjectIds: value.collapsedProjectIds.slice(),
    pinnedCollapsed: value.pinnedCollapsed, remoteCollapsed: value.remoteCollapsed, globalCollapsed: value.globalCollapsed,
    recentCollapsed: value.recentCollapsed,
    recentTaskIds: value.recentTaskIds?.filter((id: string) => tasks.some((task: TaskSession) => task.id === id)) } : undefined;
}

function validState(state: PersistedWorkbench): boolean {
  if (!state || state.version !== CURRENT_WORKBENCH_VERSION || !Array.isArray(state.hosts) ||
    !Array.isArray(state.tasks) || !Array.isArray(state.workspaces) ||
    typeof state.selectedTaskId !== 'string') {
    return false;
  }
  return state.hosts.every((host: HostProfile) => validHost(host)) &&
    state.tasks.every((task: TaskSession) => validTask(task, state.hosts)) &&
    validProjectBindings(state) && validProjectNavigation(state.projectNavigation) &&
    state.workspaces.every((workspace: ProjectWorkspace) => validWorkspace(workspace, state.hosts)) &&
    uniqueIds(state.hosts.map((host: HostProfile) => host.id)) &&
    uniqueIds(state.tasks.map((task: TaskSession) => task.id)) &&
    uniqueIds(state.workspaces.map((workspace: ProjectWorkspace) => workspace.id)) &&
    state.tasks.every((task: TaskSession) => uniqueIds(task.messages.map((message: ChatMessage) => message.id))) &&
    state.workspaces.every((workspace: ProjectWorkspace) => uniqueIds(workspace.tabs.map((tool: ToolSession) => tool.id))) &&
    (state.selectedTaskId === '' || state.tasks.some((task: TaskSession) => task.id === state.selectedTaskId));
}

/** Copies only known fields, so additional credential fields never reach Preferences. */
function persistedCopy(state: PersistedWorkbench, restore: boolean = false): PersistedWorkbench {
  const hosts: HostProfile[] = state.hosts.map((host: HostProfile): HostProfile => {
    return {
      id: host.id, name: host.name, hostname: host.hostname, port: host.port,
      username: host.username, authentication: host.authentication, credentialId: host.credentialId,
      removed: host.removed, localEnvironment: host.localEnvironment
    };
  });
  const groupedArchiveIds = state.projects.filter((project: ProjectProfile) => (project as SavedProjectArchiveGroup).archived === true)
    .map((project: ProjectProfile) => project.id);
  const tasks: TaskSession[] = state.tasks.map((task: TaskSession): TaskSession => {
    // The complete phone transcript belongs to Pi; Preferences holds only a bounded first-frame cache.
    const cached = task.scope === 'global' ? task.messages.slice(-40) : task.messages;
    const messages: ChatMessage[] = cached.map((message: ChatMessage): ChatMessage => {
      return { id: message.id, role: message.role, text: message.text, time: message.time,
        runId: message.runId, piEntryId: message.piEntryId, images: copyAgentImages(message.images), content: copyAgentContent(message.content), status: message.status, error: message.error, turnChanges: message.turnChanges };
    });
    return {
      id: task.id, scope: task.scope, title: task.title, titleSource: task.titleSource, titleRevision: task.titleRevision, hostId: task.hostId, project: task.project,
      projectId: task.projectId, locationId: task.locationId,
      directory: task.directory, projectDirectory: task.projectDirectory, workspace: copyAgentWorkspace(task.workspace), agent: task.agent, status: restore && task.scope === 'global' && task.status === 'running' ? 'idle' : task.status,
      attachments: task.attachments?.map((file: TaskAttachment) => copyAttachment(file, restore)),
      forkDraft: copyTaskForkDraft(task.forkDraft, restore), forkOrigin: copyTaskForkOrigin(task.forkOrigin),
      draft: task.draft, messages: messages, remoteHistory: task.remoteHistory, reviewed: task.reviewed, unreadReplyId: task.unreadReplyId,
      agentRunId: task.agentRunId, lastSentOrder: task.lastSentOrder, agentRunStartedAt: task.agentRunStartedAt, lastMessageAt: task.lastMessageAt,
      archived: groupedArchiveIds.includes(task.projectId) ? true : task.archived,
      pinned: groupedArchiveIds.includes(task.projectId) ? false : task.pinned, deletion: copyTaskDeletion(task.deletion)
    };
  });
  const workspaces: ProjectWorkspace[] = state.workspaces.map((workspace: ProjectWorkspace): ProjectWorkspace => {
    const tabs: ToolSession[] = workspace.tabs.map((tool: ToolSession): ToolSession => {
      return {
        id: tool.id, kind: tool.kind, label: tool.label
      };
    });
    return {
      id: workspace.id, hostId: workspace.hostId, directory: workspace.directory,
      tabs: tabs, activeTabId: workspace.activeTabId, activeTerminalId: workspace.activeTerminalId,
      toolsVisible: workspace.toolsVisible
    };
  });
  const projects: ProjectProfile[] = state.projects.map((project: ProjectProfile): ProjectProfile => {
    const locations: ProjectLocation[] = project.locations.map((location: ProjectLocation): ProjectLocation => {
      return { id: location.id, hostId: location.hostId, directory: location.directory, label: location.label, retired: location.retired };
    });
    return { id: project.id, name: project.name, locations: locations,
      defaultLocationId: project.defaultLocationId };
  });
  return {
    version: state.version, hosts: hosts, projects: projects, tasks: tasks, workspaces: workspaces,
    selectedTaskId: state.selectedTaskId && !tasks.some((task: TaskSession) => task.id === state.selectedTaskId && !task.archived) ?
      (tasks.find((task: TaskSession) => !task.archived)?.id ?? '') : state.selectedTaskId,
    setupDraft: cleanSetup(state.setupDraft), projectNavigation: copyProjectNavigation(state.projectNavigation, tasks)
  };
}

export class WorkbenchStore {
  private context: common.UIAbilityContext;
  private pendingSave: Promise<void> = Promise.resolve();
  private saveRevision: number = 0;
  private loadFailed: boolean = false;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  async load(): Promise<PersistedWorkbench> {
    try {
      await this.pendingSave.catch(() => {});
      const storage: preferences.Preferences = await preferences.getPreferences(this.context, { name: STORE_NAME });
      const value: string = await readSnapshot(storage);
      if (value.length === 0) {
        this.loadFailed = false;
        return emptyWorkbench();
      }
      const state: PersistedWorkbench = JSON.parse(value) as PersistedWorkbench;
      if (state?.version !== CURRENT_WORKBENCH_VERSION) throw new WorkbenchLoadError('version');
      if (!validState(state)) throw new Error(localized($r('app.string.app_invalid_workbench_history_references_146')));
      const restored = persistedCopy(state, true);
      if (!validState(restored)) throw new Error(localized($r('app.string.app_invalid_workbench_history_147')));
      this.loadFailed = false;
      return restored;
    } catch (error) {
      this.loadFailed = true;
      if (error instanceof WorkbenchLoadError) throw error;
      throw new WorkbenchLoadError('read');
    }
  }

  async save(state: PersistedWorkbench): Promise<void> {
    if (this.loadFailed) throw new Error(localized($r('app.string.app_the_workbench_has_not_loaded_successfully_existing_records_will_149')));
    if (!validState(state)) {
      throw new Error(localized($r('app.string.app_workbench_data_is_incomplete_and_was_not_saved_150')));
    }
    // Snapshot before queuing: fast draft updates must not save later mutations out of order.
    const serialized: string = JSON.stringify(persistedCopy(state));
    this.pendingSave = this.pendingSave.catch(() => {}).then(async (): Promise<void> => {
      const storage: preferences.Preferences = await preferences.getPreferences(this.context, { name: STORE_NAME });
      this.saveRevision += 1;
      const chunks: string[] = splitSnapshot(serialized);
      if (chunks.length > 10000) {
        throw new Error(localized($r('app.string.app_workbench_history_is_too_large_to_save_151')));
      }
      const manifest: ChunkManifest = {
        format: 'chunks-v1', generation: `${Date.now()}-${this.saveRevision}`, count: chunks.length
      };
      for (let index: number = 0; index < chunks.length; index += 1) {
        await storage.put(chunkKey(manifest, index), chunks[index]);
      }
      // Flush payload first; interrupted saves keep the previous complete snapshot readable.
      await storage.flush();
      await storage.put(STATE_KEY, JSON.stringify(manifest));
      await storage.flush();
      // Retire every obsolete generation, including snapshots left by an interrupted older save.
      // Publish and flush the new manifest first so cleanup never removes the last readable state.
      const values = await storage.getAll();
      const prefix = STATE_KEY + '_' + manifest.generation + '_';
      for (const key of Object.keys(values)) {
        if (key.startsWith(STATE_KEY + '_') && !key.startsWith(prefix)) await storage.delete(key);
      }
      await storage.flush();
    });
    await this.pendingSave;
  }
}
