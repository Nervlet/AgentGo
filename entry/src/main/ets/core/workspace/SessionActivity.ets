import { localized } from '../../shared/i18n/Localization';
import { AgentView } from '../agent/AgentRuntime';
import { TaskSession } from './WorkbenchModels';

export type SessionActivityState = 'idle' | 'running' | 'attention' | 'syncing' | 'preparing' | 'paused' | 'failed';
export interface SessionActivityEntry {
  taskId: string; state: SessionActivityState;
  runId?: string; startedAt?: number;
}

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
    if (running || unresolved || view.pendingOperation || view.synchronizing) return 'syncing';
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
  if (state === 'running') return localized($r('app.string.workspace_running'));
  if (state === 'attention') return localized($r('app.string.workspace_needs_attention'));
  if (state === 'syncing') return localized($r('app.string.workspace_sync_pending'));
  if (state === 'preparing') return localized($r('app.string.workspace_preparing'));
  if (state === 'paused') return localized($r('app.string.workspace_paused'));
  if (state === 'failed') return localized($r('app.string.workspace_failed'));
  return unread ? localized($r('app.string.workspace_new_reply')) : '';
}
export function activityDescription(state: SessionActivityState, unread: boolean = false): string {
  const status = state === 'syncing' ? localized($r('app.string.workspace_status_sync_pending_the_remote_task_may_still')) : activityLabel(state);
  return status + (unread ? (status ? '，' : '') + localized($r('app.string.workspace_new_unread_reply')) : '');
}

/** Repeated stream/usage events do not invalidate the sidebar's transient state. */
export function updateSessionActivity(entries: SessionActivityEntry[], task: TaskSession, view: AgentView, now: number = Date.now()): SessionActivityEntry[] {
  const current = entries.find((entry: SessionActivityEntry) => entry.taskId === task.id);
  let state = sessionActivity(task, view);
  // A provisional idle snapshot during restore/EOF must not drop an unresolved run or reset its ordering key.
  if (state === 'idle' && (!view.connected || view.synchronizing) && (current?.runId || current?.state === 'syncing')) state = 'syncing';
  const runId = view.snapshot ? view.snapshot.activeRunId || undefined : current?.runId;
  let startedAt: number | undefined = undefined;
  if (activityInProgress(state)) {
    if ((runId && task.agentRunId === runId) || (task.scope === 'global' && view.paused)) startedAt = task.agentRunStartedAt;
    if (startedAt === undefined && current && activityInProgress(current.state) && (!runId || runId === current.runId)) startedAt = current.startedAt;
    if (startedAt === undefined) {
      // Unknown restored work is not a new run just because the user opens it or reconnects.
      startedAt = task.status === 'running' || task.status === 'waiting' || (task.scope === 'global' && view.paused) ? task.agentRunStartedAt : now;
    }
  }
  if (current?.state === state && current.runId === runId && current.startedAt === startedAt) return entries;
  const next: SessionActivityEntry = { taskId: task.id, state, runId, startedAt };
  return current ? entries.map((entry: SessionActivityEntry) => entry.taskId === task.id ? next : entry) : entries.concat([next]);
}
