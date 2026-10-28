import { intl } from '@kit.LocalizationKit';
import { localized, localizationLocale } from '../../shared/i18n/Localization';
import { AgentView } from '../agent/AgentRuntime';
import { AgentContentBlock } from '../agent/AgentProtocol';
import { PersistedWorkbench, TaskSession, taskDisplayTitle, isTaskDraft, pinnedTaskSessions } from '../workspace/WorkbenchModels';
import { sessionActivity } from '../workspace/SessionActivity';

export type TaskSurfaceState = 'idle' | 'preparing' | 'thinking' | 'tool' | 'running' | 'syncing' | 'attention' | 'paused' | 'reply' | 'finished' | 'stopped' | 'failed';
export interface TaskSurfaceItem {
  taskId: string; title: string; project: string; location: string; scope: string;
  state: TaskSurfaceState; label: string; detail: string; updatedAt: number; hasReply: boolean;
  /** Stable keys identify app-authored presentation; unmarked user/model content stays unchanged. */
  labelKey?: string; detailKey?: string; titleKey?: string; locationKey?: string; projectKey?: string;
}
export interface TaskSurfaceSnapshot {
  version: number; generatedAt: number; primary: TaskSurfaceItem; items: TaskSurfaceItem[]; summaryTaskIds: string[]; pinnedTaskIds: string[]; recentTaskIds: string[]; pinnedCount: number; recentCount: number;
  runningCount: number; attentionCount: number; syncingCount: number; replyCount: number; activeCount: number; totalCount: number;
}
export interface TaskSurfaceObservation { taskId: string; view: AgentView; observedAt: number; }
export interface TaskSurfaceFormData {
  items: TaskSurfaceItem[]; primary: TaskSurfaceItem; mode: TaskCardList; countLabel: string; updatedLabel: string; totalCount: number; refreshLabel: string;
  moreCount: number; dimension: number; formId: string;
}
export interface TaskSurfaceFormBinding { card: TaskSurfaceFormData; }
export type TaskCardList = 'pinned' | 'recent';
export interface TaskCardSettings { formId: string; dimension: number; list: TaskCardList; temporary: boolean; }
export interface TaskCardDraft { formId: string; list: TaskCardList; error: string; }
export const TASK_SURFACE_FRESH_MS: number = 60000;

export function emptyTaskSurfaceItem(): TaskSurfaceItem {
  return { taskId: '', title: localized($r('app.string.application_no_running_tasks')), project: '', location: '', scope: '', state: 'idle', label: localized($r('app.string.application_no_running_tasks')),
    detail: localized($r('app.string.application_tasks_needing_attention_and_new_replies_appear_here')), updatedAt: 0, hasReply: false };
}
export function emptyTaskSurface(): TaskSurfaceSnapshot {
  return { version: 3, generatedAt: 0, primary: emptyTaskSurfaceItem(), items: [], summaryTaskIds: [], pinnedTaskIds: [], recentTaskIds: [], pinnedCount: 0, recentCount: 0,
    runningCount: 0, attentionCount: 0, syncingCount: 0, replyCount: 0, activeCount: 0, totalCount: 0 };
}
export function surfaceRunning(state: TaskSurfaceState): boolean {
  return state === 'preparing' || state === 'thinking' || state === 'tool' || state === 'running';
}
export function surfaceTone(state: TaskSurfaceState): string {
  if (state === 'failed') return 'error';
  if (state === 'attention' || state === 'syncing' || state === 'paused') return 'warning';
  return 'neutral';
}
/** Finite resources are safe to persist; arbitrary resource names are never evaluated. */
function surfaceTextResource(key: string): Resource | undefined {
  switch (key) {
    case 'awaiting_sync': return $r('app.string.application_awaiting_sync');
    case 'compact_context': return $r('app.string.application_compact_context');
    case 'compacting_chat': return $r('app.string.application_compacting_chat');
    case 'complete_connection_authentication': return $r('app.string.application_complete_connection_authentication');
    case 'connecting_or_submitting_task': return $r('app.string.application_connecting_or_submitting_task');
    case 'delegate_remote_task': return $r('app.string.application_delegate_remote_task');
    case 'edit_file': return $r('app.string.application_edit_file');
    case 'executing': return $r('app.string.application_executing');
    case 'execution_failed': return $r('app.string.application_execution_failed');
    case 'execution_interrupted': return $r('app.string.application_execution_interrupted');
    case 'find_files': return $r('app.string.application_find_files');
    case 'generating_reply': return $r('app.string.application_generating_reply');
    case 'needs_your_attention': return $r('app.string.application_needs_your_attention');
    case 'new_reply': return $r('app.string.application_new_reply');
    case 'open_task_to_continue': return $r('app.string.application_open_task_to_continue');
    case 'open_task_to_see_details': return $r('app.string.application_open_task_to_see_details');
    case 'open_task_to_take_action': return $r('app.string.application_open_task_to_take_action');
    case 'open_the_app_to_check_progress': return $r('app.string.application_open_the_app_to_check_progress');
    case 'paused': return $r('app.string.application_paused');
    case 'phone_assistant': return $r('app.string.application_phone_assistant');
    case 'preparing': return $r('app.string.application_preparing');
    case 'read_file': return $r('app.string.application_read_file');
    case 'remote_host': return $r('app.string.application_remote_host');
    case 'responding': return $r('app.string.application_responding');
    case 'retrying': return $r('app.string.application_retrying');
    case 'retrying_request': return $r('app.string.application_retrying_request');
    case 'return_to_the_app_to_continue': return $r('app.string.application_return_to_the_app_to_continue');
    case 'run_command': return $r('app.string.application_run_command');
    case 'stopped': return $r('app.string.application_stopped');
    case 'tap_to_view_chat': return $r('app.string.application_tap_to_view_chat');
    case 'tap_to_view_reply': return $r('app.string.application_tap_to_view_reply');
    case 'thinking': return $r('app.string.application_thinking');
    case 'this_device': return $r('app.string.application_this_device');
    case 'turn_finished': return $r('app.string.application_turn_finished');
    case 'verify_host_identity': return $r('app.string.application_verify_host_identity');
    case 'waiting_to_start': return $r('app.string.application_waiting_to_start');
    case 'working_on_task': return $r('app.string.application_working_on_task');
    case 'write_file': return $r('app.string.application_write_file');
    case 'new_session': return $r('app.string.workspace_new_session');
    case 'new_task': return $r('app.string.workspace_new_task');
    case 'ssh_terminal': return $r('app.string.workspace_ssh_terminal');
    default: return undefined;
  }
}
function surfaceText(key: string | undefined, fallback: string): string {
  const resource = key ? surfaceTextResource(key) : undefined;
  return resource ? localized(resource) : fallback;
}
function placeholderTitleKey(task: TaskSession): string | undefined {
  if (task.titleSource !== 'placeholder') return undefined;
  const title = taskDisplayTitle(task);
  if (title === localized($r('app.string.workspace_ssh_terminal'))) return 'ssh_terminal';
  if (title === localized($r('app.string.workspace_new_task'))) return 'new_task';
  return 'new_session';
}
function stateLabelKey(state: TaskSurfaceState): string {
  if (state === 'preparing') return 'preparing';
  if (state === 'thinking') return 'thinking';
  if (state === 'tool') return 'executing';
  if (state === 'running') return 'responding';
  if (state === 'syncing') return 'awaiting_sync';
  if (state === 'attention') return 'needs_your_attention';
  if (state === 'paused') return 'paused';
  if (state === 'reply') return 'new_reply';
  if (state === 'finished') return 'turn_finished';
  if (state === 'stopped') return 'stopped';
  if (state === 'failed') return 'execution_failed';
  return 'waiting_to_start';
}
export function freshTaskSurfaceItem(item: TaskSurfaceItem, now: number): TaskSurfaceItem {
  if (!item.taskId) return emptyTaskSurfaceItem();
  const expired = surfaceRunning(item.state) && !(item.updatedAt > 0 && now - item.updatedAt < TASK_SURFACE_FRESH_MS);
  const state: TaskSurfaceState = expired ? 'syncing' : item.state;
  const labelKey = expired ? 'awaiting_sync' : item.labelKey ?? stateLabelKey(state);
  const detailKey = expired ? 'open_the_app_to_check_progress' : item.detailKey;
  const projectKey = item.scope === 'global' ? 'phone_assistant' : item.projectKey;
  const locationKey = item.scope === 'global' ? 'this_device' : item.locationKey;
  return { taskId: item.taskId, title: surfaceText(item.titleKey, item.title),
    project: surfaceText(projectKey, item.project), location: surfaceText(locationKey, item.location), scope: item.scope, state,
    label: surfaceText(labelKey, item.label), detail: surfaceText(detailKey, item.detail),
    updatedAt: item.updatedAt, hasReply: item.hasReply, labelKey, detailKey,
    titleKey: item.titleKey, locationKey, projectKey };
}
export function freshTaskSurface(snapshot: TaskSurfaceSnapshot, now: number = Date.now()): TaskSurfaceSnapshot {
  const items = snapshot.items.map((item: TaskSurfaceItem) => freshTaskSurfaceItem(item, now));
  const stale = now - snapshot.generatedAt >= TASK_SURFACE_FRESH_MS;
  const expired = stale ? snapshot.runningCount : snapshot.items.filter((item: TaskSurfaceItem) =>
    surfaceRunning(item.state) && !surfaceRunning(freshTaskSurfaceItem(item, now).state)).length;
  return { version: 3, generatedAt: snapshot.generatedAt, items, summaryTaskIds: snapshot.summaryTaskIds, pinnedTaskIds: snapshot.pinnedTaskIds, recentTaskIds: snapshot.recentTaskIds,
    pinnedCount: snapshot.pinnedCount, recentCount: snapshot.recentCount,
    primary: items.find((item: TaskSurfaceItem) => item.taskId === snapshot.summaryTaskIds[0]) ?? freshTaskSurfaceItem(snapshot.primary, now),
    runningCount: Math.max(0, snapshot.runningCount - expired), attentionCount: snapshot.attentionCount,
    syncingCount: snapshot.syncingCount + expired, replyCount: snapshot.replyCount,
    activeCount: snapshot.activeCount, totalCount: snapshot.totalCount };
}
function knownToolKey(name: string): string {
  if (name === 'bash' || name === 'remote_exec') return 'run_command';
  if (name === 'read' || name === 'read_file') return 'read_file';
  if (name === 'write' || name === 'write_file') return 'write_file';
  if (name === 'edit' || name === 'edit_file') return 'edit_file';
  if (name === 'grep' || name === 'find' || name === 'ls') return 'find_files';
  if (name === 'delegate_session') return 'delegate_remote_task';
  return 'working_on_task';
}
function runningContent(view: AgentView): AgentContentBlock[] {
  const snapshot = view.snapshot;
  if (!snapshot?.activeRunId) return [];
  const messages = snapshot.messages.filter(message => message.role === 'assistant' && message.runId === snapshot.activeRunId);
  return messages[messages.length - 1]?.content ?? [];
}
function visibleTasks(state: PersistedWorkbench): TaskSession[] {
  return state.tasks.filter(task => !task.archived && !isTaskDraft(task) && (task.scope === 'global' ||
    state.projects.some(project => project.id === task.projectId)))
    .slice().sort((a, b) => (b.lastSentOrder ?? 0) - (a.lastSentOrder ?? 0));
}
function taskSurfaceItem(state: PersistedWorkbench, task: TaskSession, observation?: TaskSurfaceObservation): TaskSurfaceItem {
  const view = observation?.view;
  const activity = sessionActivity(task, view);
  const host = state.hosts.find(item => item.id === task.hostId);
  const project = state.projects.find(item => item.id === task.projectId);
  const item: TaskSurfaceItem = { taskId: task.id, title: taskDisplayTitle(task).slice(0, 160),
    project: task.scope === 'global' ? localized($r('app.string.application_phone_assistant')) : (project?.name ?? task.project).slice(0, 80),
    location: task.scope === 'global' ? localized($r('app.string.application_this_device')) : (host?.name ?? localized($r('app.string.application_remote_host'))).slice(0, 80),
    labelKey: 'waiting_to_start', detailKey: 'open_task_to_continue',
    titleKey: placeholderTitleKey(task),
    projectKey: task.scope === 'global' ? 'phone_assistant' : undefined,
    locationKey: task.scope === 'global' ? 'this_device' : !host ? 'remote_host' : undefined,
    scope: task.scope, state: 'idle', label: localized($r('app.string.application_waiting_to_start')), detail: localized($r('app.string.application_open_task_to_continue')), updatedAt: observation?.observedAt ?? 0,
    hasReply: !!task.unreadReplyId };
  if (activity === 'attention') {
    item.state = 'attention'; item.labelKey = 'needs_your_attention'; item.label = localized($r('app.string.application_needs_your_attention'));
    item.detailKey = view?.sshState.phase === 'verify' ? 'verify_host_identity' : view?.sshState.phase === 'auth' ? 'complete_connection_authentication' : 'open_task_to_take_action';
    item.detail = view?.sshState.phase === 'verify' ? localized($r('app.string.application_verify_host_identity')) : view?.sshState.phase === 'auth' ? localized($r('app.string.application_complete_connection_authentication')) : localized($r('app.string.application_open_task_to_take_action'));
  } else if (activity === 'syncing') { item.state = 'syncing'; item.labelKey = 'awaiting_sync'; item.label = localized($r('app.string.application_awaiting_sync')); item.detailKey = 'open_the_app_to_check_progress'; item.detail = localized($r('app.string.application_open_the_app_to_check_progress')); }
  else if (activity === 'paused') { item.state = 'paused'; item.labelKey = 'paused'; item.label = localized($r('app.string.application_paused')); item.detailKey = 'return_to_the_app_to_continue'; item.detail = localized($r('app.string.application_return_to_the_app_to_continue')); }
  else if (activity === 'failed' || view?.snapshot?.status === 'interrupted') {
    item.state = 'failed'; item.labelKey = view?.snapshot?.status === 'interrupted' ? 'execution_interrupted' : 'execution_failed';
    item.label = view?.snapshot?.status === 'interrupted' ? localized($r('app.string.application_execution_interrupted')) : localized($r('app.string.application_execution_failed')); item.detailKey = 'open_task_to_see_details'; item.detail = localized($r('app.string.application_open_task_to_see_details'));
  } else if (activity === 'preparing') { item.state = 'preparing'; item.labelKey = 'preparing'; item.label = localized($r('app.string.application_preparing')); item.detailKey = 'connecting_or_submitting_task'; item.detail = localized($r('app.string.application_connecting_or_submitting_task')); }
  else if (activity === 'running' && view) {
    item.state = 'thinking'; item.labelKey = 'thinking'; item.label = localized($r('app.string.application_thinking')); item.detailKey = 'working_on_task'; item.detail = localized($r('app.string.application_working_on_task'));
    const blocks = runningContent(view);
    const tool = blocks.find(block => block.type === 'toolCall' && block.status === 'running');
    if (tool) { item.state = 'tool'; item.labelKey = 'executing'; item.label = localized($r('app.string.application_executing')); item.detailKey = knownToolKey(tool.toolName ?? ''); item.detail = surfaceText(item.detailKey, ''); }
    else if (view.activity?.type === 'compacting') { item.labelKey = 'compact_context'; item.label = localized($r('app.string.application_compact_context')); item.detailKey = 'compacting_chat'; item.detail = localized($r('app.string.application_compacting_chat')); }
    else if (view.activity?.type === 'retrying') { item.labelKey = 'retrying'; item.label = localized($r('app.string.application_retrying')); item.detailKey = 'retrying_request'; item.detail = localized($r('app.string.application_retrying_request')); }
    else if (blocks[blocks.length - 1]?.type === 'text') { item.state = 'running'; item.labelKey = 'responding'; item.label = localized($r('app.string.application_responding')); item.detailKey = 'generating_reply'; item.detail = localized($r('app.string.application_generating_reply')); }
  } else if (item.hasReply) { item.state = 'reply'; item.labelKey = 'new_reply'; item.label = localized($r('app.string.application_new_reply')); item.detailKey = 'tap_to_view_reply'; item.detail = localized($r('app.string.application_tap_to_view_reply')); }
  else if (view?.connected && view.snapshot?.messages.filter(message => message.role === 'assistant').slice(-1)[0]?.status === 'interrupted') {
    item.state = 'stopped'; item.labelKey = 'stopped'; item.label = localized($r('app.string.application_stopped')); item.detailKey = 'tap_to_view_chat'; item.detail = localized($r('app.string.application_tap_to_view_chat'));
  } else if (task.status === 'completed' || view?.snapshot?.status === 'completed' ||
    (view?.connected && view.snapshot?.messages.filter(message => message.role === 'assistant').slice(-1)[0]?.status === 'completed')) {
    // A finished assistant turn is not proof that the user's objective succeeded.
    item.state = 'finished'; item.labelKey = 'turn_finished'; item.label = localized($r('app.string.application_turn_finished')); item.detailKey = 'tap_to_view_reply'; item.detail = localized($r('app.string.application_tap_to_view_reply'));
  }
  return item;
}
function surfacePriority(item: TaskSurfaceItem): number {
  if (item.state === 'attention' || item.state === 'failed') return 5;
  if (surfaceRunning(item.state)) return 4;
  if (item.state === 'syncing' || item.state === 'paused') return 3;
  if (item.hasReply) return 2;
  return 0;
}
/** Display-only projection of the same pinned/MRU groups used by the main task list. */
export function buildTaskSurface(state: PersistedWorkbench, observations: TaskSurfaceObservation[], now: number = Date.now()): TaskSurfaceSnapshot {
  const all = visibleTasks(state).map(task =>
    freshTaskSurfaceItem(taskSurfaceItem(state, task, observations.find(entry => entry.taskId === task.id)), now));
  const active = all.filter(item => surfacePriority(item) > 0).sort((a, b) => surfacePriority(b) - surfacePriority(a));
  const summaryTaskIds = active.slice(0, 3).map(item => item.taskId);
  const pinned = pinnedTaskSessions(state.projects, state.tasks);
  // The desktop card's recent list is now a running-session list; keep the field names for cache compatibility.
  const running = active.filter(item => surfaceRunning(item.state));
  const pinnedTaskIds = pinned.slice(0, 8).map(task => task.id);
  const recentTaskIds = running.slice(0, 8).map(item => item.taskId);
  const items = all.filter(item => summaryTaskIds.includes(item.taskId) || pinnedTaskIds.includes(item.taskId) || recentTaskIds.includes(item.taskId));
  return { version: 3, generatedAt: now, primary: active[0] ?? emptyTaskSurfaceItem(), items, summaryTaskIds, pinnedTaskIds, recentTaskIds,
    pinnedCount: pinned.length, recentCount: running.length,
    runningCount: running.length,
    attentionCount: all.filter(item => item.state === 'attention' || item.state === 'failed').length,
    syncingCount: all.filter(item => item.state === 'syncing' || item.state === 'paused').length,
    replyCount: all.filter(item => item.hasReply).length, activeCount: active.length, totalCount: all.length };
}
export function taskSurfaceCounts(snapshot: TaskSurfaceSnapshot): string {
  const parts: string[] = [];
  if (snapshot.attentionCount > 0) parts.push(localized($r('app.string.application_attention_count'), snapshot.attentionCount));
  if (snapshot.runningCount > 0) parts.push(localized($r('app.string.application_running_count'), snapshot.runningCount));
  if (snapshot.syncingCount > 0) parts.push(localized($r('app.string.application_syncing_count'), snapshot.syncingCount));
  if (snapshot.replyCount > 0) parts.push(localized($r('app.string.application_reply_count'), snapshot.replyCount));
  return parts.join(' · ');
}
export function taskSurfaceSemantic(snapshot: TaskSurfaceSnapshot): string {
  const fields: string[] = snapshot.items.map(item => JSON.stringify([item.taskId, item.title, item.project, item.location, item.scope,
    item.state, item.label, item.detail, item.labelKey, item.detailKey, item.titleKey, item.projectKey, item.locationKey, item.hasReply ? 'reply' : '']));
  fields.push(JSON.stringify(snapshot.pinnedTaskIds), JSON.stringify(snapshot.recentTaskIds), snapshot.pinnedCount.toString(),
    snapshot.recentCount.toString(), JSON.stringify(snapshot.summaryTaskIds), snapshot.runningCount.toString(), snapshot.attentionCount.toString(),
    snapshot.syncingCount.toString(), snapshot.replyCount.toString(), snapshot.activeCount.toString(), snapshot.totalCount.toString());
  return JSON.stringify(fields);
}
export function taskSurfaceUpdated(at: number, now: number = Date.now()): string {
  if (!at) return localized($r('app.string.application_waiting_to_sync'));
  const date = new Date(at), today = new Date(now);
  const formatter = date.toDateString() === today.toDateString()
    ? new intl.DateTimeFormat(localizationLocale(), { hour: '2-digit', minute: '2-digit' })
    : new intl.DateTimeFormat(localizationLocale(), { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' });
  return localized($r('app.string.application_updated_time'), formatter.format(date));
}
export function taskCardListLabel(list: TaskCardList): string { return list === 'pinned' ? localized($r('app.string.application_pinned')) : localized($r('app.string.application_running_sessions')); }
export function taskSurfaceFormData(snapshot: TaskSurfaceSnapshot, now: number = Date.now(), dimension: number = 2,
  list: TaskCardList = 'recent', formId: string = '', refreshLabel: string = ''): TaskSurfaceFormData {
  const value = freshTaskSurface(snapshot, now);
  const ids = list === 'pinned' ? value.pinnedTaskIds : value.recentTaskIds;
  const items: TaskSurfaceItem[] = [];
  ids.forEach(id => { const item = value.items.find(entry => entry.taskId === id); if (item) items.push(item); });
  const primary = items[0] ?? emptyTaskSurfaceItem();
  if (items.length === 0) {
    primary.title = list === 'pinned' ? localized($r('app.string.application_no_pinned_tasks_yet')) : localized($r('app.string.application_no_running_sessions'));
    primary.detail = list === 'pinned' ? localized($r('app.string.application_pin_a_chat_in_the_task_list')) : localized($r('app.string.application_start_a_task_to_see_it_here'));
  }
  const totalCount = list === 'pinned' ? value.pinnedCount : value.recentCount;
  const updatedAt = items.length > 0 ? items.reduce((at, item) => Math.min(at, item.updatedAt), items[0].updatedAt) : value.generatedAt;
  return { items, primary, mode: list, dimension, formId, totalCount, refreshLabel,
    countLabel: list === 'pinned' ? taskCardListLabel(list) : localized($r('app.string.application_running')), updatedLabel: taskSurfaceUpdated(updatedAt, now),
    moreCount: Math.max(0, totalCount - items.length) };
}
function decodedSurfaceKey(value: string | undefined): string | undefined {
  if (value === undefined) return undefined;
  if (typeof value !== 'string' || !surfaceTextResource(value)) throw new Error(localized($r('app.string.application_task_status_is_unavailable')));
  return value;
}
function decodedItem(value: TaskSurfaceItem): TaskSurfaceItem {
  const states: string[] = ['idle', 'preparing', 'thinking', 'tool', 'running', 'syncing', 'attention', 'paused', 'reply', 'finished', 'stopped', 'failed'];
  if (!value || !states.includes(value.state) || typeof value.hasReply !== 'boolean' || !Number.isFinite(value.updatedAt) || value.updatedAt < 0 ||
    ![value.taskId, value.title, value.project, value.location, value.scope, value.label, value.detail]
      .every(field => typeof field === 'string' && field.length <= 256)) throw new Error(localized($r('app.string.application_task_status_is_unavailable')));
  return { taskId: value.taskId, title: value.title, project: value.project, location: value.location, scope: value.scope,
    state: value.state, label: value.label, detail: value.detail, updatedAt: value.updatedAt, hasReply: value.hasReply,
    labelKey: decodedSurfaceKey(value.labelKey), detailKey: decodedSurfaceKey(value.detailKey),
    titleKey: decodedSurfaceKey(value.titleKey), locationKey: decodedSurfaceKey(value.locationKey), projectKey: decodedSurfaceKey(value.projectKey) };
}
export function decodeTaskSurface(text: string): TaskSurfaceSnapshot {
  const value = JSON.parse(text) as TaskSurfaceSnapshot;
  if (value.version !== 3 || !Array.isArray(value.items) || value.items.length > 19 || !Array.isArray(value.summaryTaskIds) ||
    value.summaryTaskIds.length > 3 || !Array.isArray(value.pinnedTaskIds) || value.pinnedTaskIds.length > 8 ||
    !Array.isArray(value.recentTaskIds) || value.recentTaskIds.length > 8 || ![value.pinnedCount, value.recentCount, value.generatedAt, value.runningCount, value.attentionCount, value.syncingCount,
    value.replyCount, value.activeCount, value.totalCount].every(number => Number.isFinite(number) && number >= 0)) throw new Error(localized($r('app.string.application_task_status_is_unavailable')));
  const items = value.items.map(item => decodedItem(item));
  if (value.summaryTaskIds.concat(value.pinnedTaskIds, value.recentTaskIds).some(id => typeof id !== 'string' || !items.some(item => item.taskId === id))) throw new Error(localized($r('app.string.application_task_status_is_unavailable')));
  return { version: 3, generatedAt: value.generatedAt, items, summaryTaskIds: value.summaryTaskIds.slice(), pinnedTaskIds: value.pinnedTaskIds.slice(), recentTaskIds: value.recentTaskIds.slice(),
    pinnedCount: value.pinnedCount, recentCount: value.recentCount,
    primary: items.find(item => item.taskId === value.summaryTaskIds[0]) ?? emptyTaskSurfaceItem(),
    runningCount: value.runningCount, attentionCount: value.attentionCount, syncingCount: value.syncingCount,
    replyCount: value.replyCount, activeCount: value.activeCount, totalCount: value.totalCount };
}
