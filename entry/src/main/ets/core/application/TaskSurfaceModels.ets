import { AgentView } from '../agent/AgentRuntime';
import { AgentContentBlock } from '../agent/AgentProtocol';
import { PersistedWorkbench, TaskSession, isTaskDraft, pinnedTaskSessions, recentTaskSessions } from '../workspace/WorkbenchModels';
import { sessionActivity } from '../workspace/SessionActivity';

export type TaskSurfaceState = 'idle' | 'preparing' | 'thinking' | 'tool' | 'running' | 'syncing' | 'attention' | 'paused' | 'reply' | 'finished' | 'stopped' | 'failed';
export interface TaskSurfaceItem {
  taskId: string; title: string; project: string; location: string; scope: string;
  state: TaskSurfaceState; label: string; detail: string; updatedAt: number; hasReply: boolean;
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
  return { taskId: '', title: '暂无运行任务', project: '', location: '', scope: '', state: 'idle', label: '暂无运行任务',
    detail: '需要处理的任务和新回复会显示在这里', updatedAt: 0, hasReply: false };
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
export function freshTaskSurfaceItem(item: TaskSurfaceItem, now: number): TaskSurfaceItem {
  if (!surfaceRunning(item.state) || (item.updatedAt > 0 && now - item.updatedAt < TASK_SURFACE_FRESH_MS)) return item;
  return { taskId: item.taskId, title: item.title, project: item.project, location: item.location, scope: item.scope, state: 'syncing',
    label: '状态待同步', detail: '打开 App 确认最新进展', updatedAt: item.updatedAt, hasReply: item.hasReply };
}
export function freshTaskSurface(snapshot: TaskSurfaceSnapshot, now: number = Date.now()): TaskSurfaceSnapshot {
  const items = snapshot.items.map((item: TaskSurfaceItem) => freshTaskSurfaceItem(item, now));
  const stale = now - snapshot.generatedAt >= TASK_SURFACE_FRESH_MS;
  const expired = stale ? snapshot.runningCount : snapshot.items.filter((item: TaskSurfaceItem) =>
    surfaceRunning(item.state) && !surfaceRunning(freshTaskSurfaceItem(item, now).state)).length;
  return { version: 3, generatedAt: snapshot.generatedAt, items, summaryTaskIds: snapshot.summaryTaskIds, pinnedTaskIds: snapshot.pinnedTaskIds, recentTaskIds: snapshot.recentTaskIds,
    pinnedCount: snapshot.pinnedCount, recentCount: snapshot.recentCount,
    primary: items.find((item: TaskSurfaceItem) => item.taskId === snapshot.summaryTaskIds[0]) ?? snapshot.primary,
    runningCount: Math.max(0, snapshot.runningCount - expired), attentionCount: snapshot.attentionCount,
    syncingCount: snapshot.syncingCount + expired, replyCount: snapshot.replyCount,
    activeCount: snapshot.activeCount, totalCount: snapshot.totalCount };
}
function knownToolName(name: string): string {
  if (name === 'bash' || name === 'remote_exec') return '执行命令';
  if (name === 'read' || name === 'read_file') return '读取文件';
  if (name === 'write' || name === 'write_file') return '写入文件';
  if (name === 'edit' || name === 'edit_file') return '修改文件';
  if (name === 'grep' || name === 'find' || name === 'ls') return '查找文件';
  if (name === 'delegate_session') return '委派远程任务';
  return '正在处理任务';
}
function runningContent(view: AgentView): AgentContentBlock[] {
  const snapshot = view.snapshot;
  if (!snapshot?.activeRunId) return [];
  const messages = snapshot.messages.filter(message => message.role === 'assistant' && message.runId === snapshot.activeRunId);
  return messages[messages.length - 1]?.content ?? [];
}
function visibleTasks(state: PersistedWorkbench): TaskSession[] {
  return state.tasks.filter(task => !task.archived && !isTaskDraft(task) && (task.scope === 'global' ||
    state.projects.some(project => project.id === task.projectId && !project.archived)))
    .slice().sort((a, b) => (b.lastSentOrder ?? 0) - (a.lastSentOrder ?? 0));
}
function taskSurfaceItem(state: PersistedWorkbench, task: TaskSession, observation?: TaskSurfaceObservation): TaskSurfaceItem {
  const view = observation?.view;
  const activity = sessionActivity(task, view);
  const host = state.hosts.find(item => item.id === task.hostId);
  const project = state.projects.find(item => item.id === task.projectId);
  const item: TaskSurfaceItem = { taskId: task.id, title: task.title.slice(0, 160),
    project: task.scope === 'global' ? '手机助手' : (project?.name ?? task.project).slice(0, 80),
    location: task.scope === 'global' ? '本机' : (host?.name ?? '远程机器').slice(0, 80),
    scope: task.scope, state: 'idle', label: '等待开始', detail: '打开任务继续', updatedAt: observation?.observedAt ?? 0,
    hasReply: !!task.unreadReplyId };
  if (activity === 'attention') {
    item.state = 'attention'; item.label = '需要你处理';
    item.detail = view?.sshState.phase === 'verify' ? '确认主机身份' : view?.sshState.phase === 'auth' ? '完成连接验证' : '打开任务处理';
  } else if (activity === 'syncing') { item.state = 'syncing'; item.label = '状态待同步'; item.detail = '打开 App 确认最新进展'; }
  else if (activity === 'paused') { item.state = 'paused'; item.label = '已暂停'; item.detail = '返回 App 继续'; }
  else if (activity === 'failed' || view?.snapshot?.status === 'interrupted') {
    item.state = 'failed'; item.label = view?.snapshot?.status === 'interrupted' ? '运行中断' : '运行失败'; item.detail = '打开任务查看原因';
  } else if (activity === 'preparing') { item.state = 'preparing'; item.label = '准备中'; item.detail = '连接或提交任务'; }
  else if (activity === 'running' && view) {
    item.state = 'thinking'; item.label = '思考中'; item.detail = '正在处理任务';
    const blocks = runningContent(view);
    const tool = blocks.find(block => block.type === 'toolCall' && block.status === 'running');
    if (tool) { item.state = 'tool'; item.label = '正在执行'; item.detail = knownToolName(tool.toolName ?? ''); }
    else if (view.activity?.type === 'compacting') { item.label = '整理上下文'; item.detail = '正在整理会话'; }
    else if (view.activity?.type === 'retrying') { item.label = '重试中'; item.detail = '正在重试请求'; }
    else if (blocks[blocks.length - 1]?.type === 'text') { item.state = 'running'; item.label = '正在回复'; item.detail = '正在生成回复'; }
  } else if (item.hasReply) { item.state = 'reply'; item.label = '有新回复'; item.detail = '点按查看回复'; }
  else if (view?.connected && view.snapshot?.messages.filter(message => message.role === 'assistant').slice(-1)[0]?.status === 'interrupted') {
    item.state = 'stopped'; item.label = '已停止'; item.detail = '点按查看会话';
  } else if (task.status === 'completed' || view?.snapshot?.status === 'completed' ||
    (view?.connected && view.snapshot?.messages.filter(message => message.role === 'assistant').slice(-1)[0]?.status === 'completed')) {
    // A finished assistant turn is not proof that the user's objective succeeded.
    item.state = 'finished'; item.label = '本轮已结束'; item.detail = '点按查看回复';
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
  const recent = recentTaskSessions(state.projects, state.tasks, state.projectNavigation?.recentTaskIds ?? []);
  const pinnedTaskIds = pinned.slice(0, 8).map(task => task.id);
  const recentTaskIds = recent.map(task => task.id);
  const items = all.filter(item => summaryTaskIds.includes(item.taskId) || pinnedTaskIds.includes(item.taskId) || recentTaskIds.includes(item.taskId));
  return { version: 3, generatedAt: now, primary: active[0] ?? emptyTaskSurfaceItem(), items, summaryTaskIds, pinnedTaskIds, recentTaskIds,
    pinnedCount: pinned.length, recentCount: recent.length,
    runningCount: all.filter(item => surfaceRunning(item.state)).length,
    attentionCount: all.filter(item => item.state === 'attention' || item.state === 'failed').length,
    syncingCount: all.filter(item => item.state === 'syncing' || item.state === 'paused').length,
    replyCount: all.filter(item => item.hasReply).length, activeCount: active.length, totalCount: all.length };
}
export function taskSurfaceCounts(snapshot: TaskSurfaceSnapshot): string {
  const parts: string[] = [];
  if (snapshot.attentionCount > 0) parts.push(snapshot.attentionCount + ' 项待处理');
  if (snapshot.runningCount > 0) parts.push(snapshot.runningCount + ' 项进行中');
  if (snapshot.syncingCount > 0) parts.push(snapshot.syncingCount + ' 项待同步');
  if (snapshot.replyCount > 0) parts.push(snapshot.replyCount + ' 项有新回复');
  return parts.join(' · ');
}
export function taskSurfaceSemantic(snapshot: TaskSurfaceSnapshot): string {
  const fields: string[] = snapshot.items.map(item => JSON.stringify([item.taskId, item.title, item.project, item.location, item.scope,
    item.state, item.label, item.detail, item.hasReply ? 'reply' : '']));
  fields.push(JSON.stringify(snapshot.pinnedTaskIds), JSON.stringify(snapshot.recentTaskIds), snapshot.pinnedCount.toString(),
    snapshot.recentCount.toString(), JSON.stringify(snapshot.summaryTaskIds), snapshot.runningCount.toString(), snapshot.attentionCount.toString(),
    snapshot.syncingCount.toString(), snapshot.replyCount.toString(), snapshot.activeCount.toString(), snapshot.totalCount.toString());
  return JSON.stringify(fields);
}
export function taskSurfaceUpdated(at: number, now: number = Date.now()): string {
  if (!at) return '等待同步';
  const date = new Date(at), today = new Date(now);
  const time = date.getHours().toString().padStart(2, '0') + ':' + date.getMinutes().toString().padStart(2, '0');
  const day = date.toDateString() === today.toDateString() ? '' : (date.getMonth() + 1) + '/' + date.getDate() + ' ';
  return '更新于 ' + day + time;
}
export function taskCardListLabel(list: TaskCardList): string { return list === 'pinned' ? '已置顶' : '最近会话'; }
export function taskSurfaceFormData(snapshot: TaskSurfaceSnapshot, now: number = Date.now(), dimension: number = 2,
  list: TaskCardList = 'recent', formId: string = '', refreshLabel: string = ''): TaskSurfaceFormData {
  const value = freshTaskSurface(snapshot, now);
  const ids = list === 'pinned' ? value.pinnedTaskIds : value.recentTaskIds;
  const items: TaskSurfaceItem[] = [];
  ids.forEach(id => { const item = value.items.find(entry => entry.taskId === id); if (item) items.push(item); });
  const primary = items[0] ?? emptyTaskSurfaceItem();
  if (items.length === 0) {
    primary.title = list === 'pinned' ? '还没有置顶任务' : '还没有最近会话';
    primary.detail = list === 'pinned' ? '在任务列表中置顶会话' : '打开会话后会显示在这里';
  }
  const totalCount = list === 'pinned' ? value.pinnedCount : value.recentCount;
  const updatedAt = items.length > 0 ? items.reduce((at, item) => Math.min(at, item.updatedAt), items[0].updatedAt) : value.generatedAt;
  return { items, primary, mode: list, dimension, formId, totalCount, refreshLabel,
    countLabel: taskCardListLabel(list), updatedLabel: taskSurfaceUpdated(updatedAt, now),
    moreCount: Math.max(0, totalCount - items.length) };
}
function decodedItem(value: TaskSurfaceItem): TaskSurfaceItem {
  const states: string[] = ['idle', 'preparing', 'thinking', 'tool', 'running', 'syncing', 'attention', 'paused', 'reply', 'finished', 'stopped', 'failed'];
  if (!value || !states.includes(value.state) || typeof value.hasReply !== 'boolean' || !Number.isFinite(value.updatedAt) || value.updatedAt < 0 ||
    ![value.taskId, value.title, value.project, value.location, value.scope, value.label, value.detail]
      .every(field => typeof field === 'string' && field.length <= 256)) throw new Error('任务状态暂时无法读取');
  return { taskId: value.taskId, title: value.title, project: value.project, location: value.location, scope: value.scope,
    state: value.state, label: value.label, detail: value.detail, updatedAt: value.updatedAt, hasReply: value.hasReply };
}
export function decodeTaskSurface(text: string): TaskSurfaceSnapshot {
  const value = JSON.parse(text) as TaskSurfaceSnapshot;
  if (value.version !== 3 || !Array.isArray(value.items) || value.items.length > 19 || !Array.isArray(value.summaryTaskIds) ||
    value.summaryTaskIds.length > 3 || !Array.isArray(value.pinnedTaskIds) || value.pinnedTaskIds.length > 8 ||
    !Array.isArray(value.recentTaskIds) || value.recentTaskIds.length > 8 || ![value.pinnedCount, value.recentCount, value.generatedAt, value.runningCount, value.attentionCount, value.syncingCount,
    value.replyCount, value.activeCount, value.totalCount].every(number => Number.isFinite(number) && number >= 0)) throw new Error('任务状态暂时无法读取');
  const items = value.items.map(item => decodedItem(item));
  if (value.summaryTaskIds.concat(value.pinnedTaskIds, value.recentTaskIds).some(id => typeof id !== 'string' || !items.some(item => item.taskId === id))) throw new Error('任务状态暂时无法读取');
  return { version: 3, generatedAt: value.generatedAt, items, summaryTaskIds: value.summaryTaskIds.slice(), pinnedTaskIds: value.pinnedTaskIds.slice(), recentTaskIds: value.recentTaskIds.slice(),
    pinnedCount: value.pinnedCount, recentCount: value.recentCount,
    primary: items.find(item => item.taskId === value.summaryTaskIds[0]) ?? emptyTaskSurfaceItem(),
    runningCount: value.runningCount, attentionCount: value.attentionCount, syncingCount: value.syncingCount,
    replyCount: value.replyCount, activeCount: value.activeCount, totalCount: value.totalCount };
}
