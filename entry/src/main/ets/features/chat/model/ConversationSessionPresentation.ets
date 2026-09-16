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
  if (!rows.length) return '没有待发消息';
  const unsettled = rows.some((item: AgentQueuedMessage) => item.status !== 'queued');
  const label = unsettled ? '待处理' : rows.every((item: AgentQueuedMessage) => item.mode === 'followUp') ? '稍后执行' :
    rows.every((item: AgentQueuedMessage) => item.mode === 'steer') ? '补充指导' : '待发';
  return label + ' ' + rows.length + ' 条';
}
export function queuePreview(queue: AgentQueuedMessage[]): string {
  return (visibleQueue(queue)[0]?.prompt ?? '').replace(/\s+/g, ' ').trim();
}
export function queueStatusLabel(item: AgentQueuedMessage): string {
  if (item.status === 'sending') return '正在提交';
  if (item.status === 'unknown') return '等待连接后确认';
  if (item.status === 'failed') return '未发送';
  if (item.status === 'interrupted') return '任务中断 · 结果待核对';
  return item.mode === 'steer' ? '补充指导 · 等待本轮响应结束' : '稍后执行 · 等待当前任务结束';
}
export function queueCanCancel(item: AgentQueuedMessage): boolean {
  return item.status === 'queued' || item.status === 'unknown';
}
export function queueCanRestore(item: AgentQueuedMessage): boolean {
  return item.status === 'failed' || item.status === 'interrupted';
}
export function activityLabel(activity?: AgentActivity): string {
  if (activity?.type === 'compacting') return '正在压缩上下文…';
  if (activity?.type === 'retrying') return '正在重试' + (activity.attempt ? ' ' + activity.attempt + '/' + (activity.maxAttempts ?? activity.attempt) : '') + '…';
  return '';
}
