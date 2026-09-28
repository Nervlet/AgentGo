import { AgentView } from '../agent/AgentRuntime';
import { TaskSession } from './WorkbenchModels';

export type SessionActivityState = 'idle' | 'running' | 'attention' | 'syncing' | 'preparing' | 'paused' | 'failed';
export interface SessionActivityEntry { taskId: string; state: SessionActivityState; }

/** Transport/operation summaries are transient. A stored "running" task is NOT proof of a live run. */
export function sessionActivity(task: TaskSession, view?: AgentView): SessionActivityState {
  const unresolved = task.status === 'running' || task.status === 'waiting';
  if (!view || view.taskId !== task.id) return unresolved ? 'syncing' : 'idle';
  const ssh = view.sshState;
  if (ssh.requiresInteraction ?? ((ssh.phase === 'verify' || ssh.phase === 'auth') && !ssh.credentialBusy)) return 'attention';
  if (task.scope === 'global' && view.paused) {
    if (view.busy || view.snapshot?.activeRunId) return 'preparing';
    return view.error ? 'attention' : 'paused';
  }
  const running = !!view.snapshot?.activeRunId || view.snapshot?.status === 'running';
  if (!view.connected || view.synchronizing) {
    if (running || unresolved || view.pendingOperation) return 'syncing';
    return view.busy ? 'preparing' : 'idle';
  }
  if (running) return 'running';
  if (view.pendingOperation) return view.busy ? 'preparing' : 'attention';
  if (view.busy) return 'preparing';
  if (view.snapshot?.status === 'failed') return 'failed';
  return 'idle';
}

export function taskActivity(task: TaskSession, entries: SessionActivityEntry[]): SessionActivityState {
  return entries.find((entry: SessionActivityEntry) => entry.taskId === task.id)?.state ?? sessionActivity(task);
}
export function activityInProgress(state: SessionActivityState): boolean { return state !== 'idle' && state !== 'failed'; }
export function activityLabel(state: SessionActivityState, unread: boolean = false): string {
  if (state === 'running') return '运行中';
  if (state === 'attention') return '待处理';
  if (state === 'syncing') return '待同步';
  if (state === 'preparing') return '准备中';
  if (state === 'paused') return '已暂停';
  if (state === 'failed') return '失败';
  return unread ? '新回复' : '';
}
export function activityDescription(state: SessionActivityState, unread: boolean = false): string {
  const status = state === 'syncing' ? '状态待同步，尚不能确认远端任务是否结束' : activityLabel(state);
  return status + (unread ? (status ? '，' : '') + '有新回复未读' : '');
}

/** Repeated stream/usage events do not invalidate the sidebar's transient state. */
export function updateSessionActivity(entries: SessionActivityEntry[], task: TaskSession, view: AgentView): SessionActivityEntry[] {
  const state = sessionActivity(task, view);
  const current = entries.find((entry: SessionActivityEntry) => entry.taskId === task.id);
  if (current?.state === state) return entries;
  const next: SessionActivityEntry = { taskId: task.id, state };
  return current ? entries.map((entry: SessionActivityEntry) => entry.taskId === task.id ? next : entry) : entries.concat([next]);
}
