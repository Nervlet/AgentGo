import { localized } from '../../../shared/i18n/Localization';
import { AgentActivity, AgentQueuedMessage, AgentUsage } from '../../../core/agent/AgentProtocol';

export function tokenLabel(value: number | null | undefined): string {
  if (value === null || value === undefined || !Number.isFinite(value) || value < 0) return '—';
  if (value < 1000) return String(Math.round(value));
  if (value >= 1000000) return (value / 1000000).toFixed(value < 10000000 ? 1 : 0) + 'm';
  return (value / 1000).toFixed(value < 10000 ? 1 : 0) + 'k';
}
export function contextPercent(usage?: AgentUsage): number | undefined {
  const percent = usage?.contextUsage?.percent;
  return percent === null || percent === undefined || !Number.isFinite(percent) || percent < 0 ? undefined : percent;
}
export function contextLabel(usage?: AgentUsage): string {
  const percent = contextPercent(usage);
  return percent === undefined ? '—' : Math.round(percent) + '%';
}
export function contextProgress(usage?: AgentUsage): number {
  return Math.min(100, contextPercent(usage) ?? 0);
}
export function costLabel(usage?: AgentUsage): string {
  const cost = usage?.cost;
  return cost === undefined || !Number.isFinite(cost) || cost < 0 ? '—' : '$' + cost.toFixed(4);
}
export function sessionPanelNarrow(availableWidth: number): boolean {
  return !Number.isFinite(availableWidth) || availableWidth < 520;
}
export function sessionPanelWidth(availableWidth: number): number {
  const width = Number.isFinite(availableWidth) ? Math.max(1, availableWidth) : 340;
  return sessionPanelNarrow(width) ? width : 380;
}
export function sessionPanelScrollHeight(availableHeight: number, reserved: number): number {
  const height = Number.isFinite(availableHeight) ? availableHeight : 600;
  return Math.max(80, Math.min(440, height - reserved));
}
export function visibleQueue(queue: AgentQueuedMessage[]): AgentQueuedMessage[] {
  return queue.filter((item: AgentQueuedMessage) => item.status !== 'delivered' && item.status !== 'cancelled');
}
export function queueSummary(queue: AgentQueuedMessage[]): string {
  const rows = visibleQueue(queue);
  if (!rows.length) return localized($r('app.string.chat_no_queued_messages'));
  if (rows.every((item: AgentQueuedMessage) => queueCanDismiss(item))) return localized($r('app.string.chat_queue_review_count'), rows.length);
  const unsettled = rows.some((item: AgentQueuedMessage) => item.status !== 'queued');
  const label = unsettled ? localized($r('app.string.chat_pending')) : rows.every((item: AgentQueuedMessage) => item.mode === 'followUp') ? localized($r('app.string.chat_queue')) :
    rows.every((item: AgentQueuedMessage) => item.mode === 'steer') ? localized($r('app.string.chat_steer')) : localized($r('app.string.chat_queued'));
  return localized($r('app.string.chat_queue_count'), label, rows.length);
}
export function queuePreview(queue: AgentQueuedMessage[]): string {
  return (visibleQueue(queue)[0]?.prompt ?? '').replace(/\s+/g, ' ').trim();
}
export function queueStatusLabel(item: AgentQueuedMessage): string {
  if (item.status === 'sending') return localized($r('app.string.chat_submitting'));
  if (item.status === 'unknown') return localized($r('app.string.chat_queue_unconfirmed'));
  if (item.status === 'failed') return localized($r('app.string.chat_not_sent'));
  if (item.status === 'interrupted') return localized($r('app.string.chat_queue_interrupted'));
  return item.mode === 'steer' ? localized($r('app.string.chat_queue_guidance')) : localized($r('app.string.chat_queue_follow_up'));
}
export function queueCanCancel(item: AgentQueuedMessage): boolean {
  return item.status === 'queued' || item.status === 'unknown';
}
export function queueCanDismiss(item: AgentQueuedMessage): boolean {
  return item.status === 'failed' || item.status === 'interrupted';
}
export function queueCanRestore(item: AgentQueuedMessage): boolean {
  return item.status === 'failed' || item.status === 'interrupted';
}
export function activityLabel(activity?: AgentActivity): string {
  if (activity?.type === 'compacting') return localized($r('app.string.chat_compacting_context'));
  if (activity?.type === 'retrying') return localized($r('app.string.chat_retrying')) + (activity.attempt ? ' ' + activity.attempt + '/' + (activity.maxAttempts ?? activity.attempt) : '') + '…';
  return '';
}
