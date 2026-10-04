import { AGENT_PROVIDER_PROFILES } from '../../../core/agent/AgentProviderCatalog';

export type FeedbackSource = '手机 Agent' | '远程 Agent' | '聊天记录';
export interface FeedbackIncident {
  occurredAt: number;
  source: FeedbackSource;
  category: string;
  code: string;
  summary: string;
  modelId: string;
  connected: boolean;
}
interface RetainedIncident { taskId: string; signature: string; value: FeedbackIncident; }
interface FeedbackErrorResponse { message?: string; error?: FeedbackErrorResponse | string; }

// Retain the error message field, never the surrounding response, request or stack.
// Redact sensitive values before keeping an incident in memory or in a draft.
export function feedbackErrorSummary(message: string): string {
  let summary = message.slice(0, 16384).trim();
  const objectStart = summary.indexOf('{');
  if (objectStart >= 0) {
    let detail = '';
    try {
      const response = JSON.parse(summary.slice(objectStart)) as FeedbackErrorResponse;
      if (typeof response.message === 'string') detail = response.message;
      else if (typeof response.error === 'string') detail = response.error;
      else if (typeof response.error?.message === 'string') detail = response.error.message;
    } catch (_) {}
    summary = summary.slice(0, objectStart).slice(0, 160) + (detail || '服务返回的详细内容已省略');
  }
  summary = summary.replace(/-----BEGIN [^-]+-----[\s\S]*/g, '[凭据已隐藏]')
    .replace(/(?:\b(?:prompt|messages|request(?:\s+body)?|response(?:\s+body)?|payload|headers|input|context)\b|请求正文|响应正文|提示词|聊天内容)\s*[:=：][\s\S]*/i, '[请求内容已省略]')
    .split(/\r?\n/)[0]
    .replace(/\bBearer\s+[^\s"',;}]+/gi, 'Bearer [凭据已隐藏]')
    .replace(/\b(?:api[_ -]?key|access[_ -]?token|refresh[_ -]?token|token|password|passwd|passphrase|secret|authorization|cookie)\s*["']?\s*[:=]\s*(?:"[^"]*"|'[^']*'|[^\s,;}]+)/gi, '[凭据已隐藏]')
    .replace(/(?:sk[-_]|gsk_|ghp_|github_pat_|xox[baprs]-|hf_)[A-Za-z0-9_-]+/g, '[凭据已隐藏]')
    .replace(/\b(?:https?|wss?|ssh|file):\/\/[^\s<>"']+/gi, '[地址已隐藏]')
    .replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, '[邮箱已隐藏]')
    .replace(/"(?:[A-Za-z]:\\|\/)[^"\r\n]*"|'(?:[A-Za-z]:\\|\/)[^'\r\n]*'/g, '[路径已隐藏]')
    .replace(/(?:[A-Za-z]:\\|\/)[^\s<>"',;)]*/g, '[路径已隐藏]')
    .replace(/\b(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?\b/g, '[地址已隐藏]')
    .replace(/\[?[0-9a-f]*(?::[0-9a-f:.%]+){2,}\]?/gi, '[地址已隐藏]')
    .replace(/\b(?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,63}(?::\d+)?\b/g, '[地址已隐藏]')
    .replace(/[A-Za-z0-9_=-]{32,}/g, '[标识已隐藏]')
    .replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim();
  return summary.slice(0, 500) || '执行失败，未提供可显示的错误详情';
}

export function feedbackErrorCategory(message: string): string {
  if (/401|403|unauthori|forbidden|认证|鉴权|凭据|密钥/i.test(message)) return '认证或权限';
  if (/429|rate.?limit|quota|配额|限流/i.test(message)) return '配额或限流';
  if (/timeout|timed out|超时/i.test(message)) return '请求超时';
  if (/network|connect|socket|fetch|dns|网络|连接|断开/i.test(message)) return '网络或连接';
  if (/context.*(limit|length)|上下文.*(长度|限制)|token.*limit/i.test(message)) return '上下文长度';
  if (/storage|disk|sqlite|保存|存储|磁盘|读取/i.test(message)) return '存储或读取';
  return '执行失败';
}
export function feedbackErrorCode(message: string, code: string): string {
  const known = ['LOCAL_MODEL_ERROR', 'LOCAL_ERROR', 'LOCAL_STORAGE_ERROR', 'LOCAL_INTERRUPTED', 'MODEL_ERROR', 'INTERNAL_ERROR', 'INVALID_ARGUMENT', 'NOT_FOUND',
    'CONNECTION_CLOSED', 'TIMEOUT', 'AUTH_FAILED', 'PERMISSION_DENIED', 'NETWORK_ERROR', 'MODEL_NOT_FOUND',
    'PROTOCOL_MISMATCH', 'SESSION_CONFLICT', 'INVALID_CURSOR', 'HISTORY_CHANGED', 'REQUEST_CONFLICT',
    'RUN_ACTIVE', 'WORKSPACE_BUSY', 'CAPACITY_EXCEEDED', 'UPGRADE_BUSY', 'INVALID_IMAGES', 'IMAGE_MODEL_UNSUPPORTED'];
  const status = message.match(/\b(?:HTTP(?:\s+status)?|status(?:\s+code)?)\s*[:=]?\s*(4\d{2}|5\d{2})\b/i) ??
    message.match(/^\s*(4\d{2}|5\d{2})\s*:/);
  const publicCode = known.includes(code) ? code : '';
  return status ? (publicCode ? publicCode + ' / ' : '') + 'HTTP ' + status[1] : publicCode || '未提供可公开错误码';
}
export class FeedbackDiagnosticHistory {
  private incidents: RetainedIncident[] = [];
  private active: Map<string, RetainedIncident> = new Map();
  observe(taskId: string, source: FeedbackSource, message: string, code: string, connected: boolean, now: number = Date.now(), modelId: string = ''): void {
    const key = source + ':' + taskId;
    if (!message) { this.active.delete(key); return; }
    const category = feedbackErrorCategory(message), publicCode = feedbackErrorCode(message, code);
    const summary = feedbackErrorSummary(message), signature = category + ':' + summary;
    const current = this.active.get(key);
    if (current?.signature === signature && this.incidents.includes(current)) {
      if (publicCode.includes(' / ') || current.value.code === '未提供可公开错误码') current.value.code = publicCode;
      return;
    }
    const incident: RetainedIncident = { taskId, signature, value: { occurredAt: now, source, category, code: publicCode,
      summary, modelId: AGENT_PROVIDER_PROFILES.some((profile) => profile.models.some((model) => model.id === modelId)) ? modelId : '', connected } };
    this.active.set(key, incident);
    this.incidents.push(incident);
    if (this.incidents.length > 20) {
      const removed = this.incidents.shift()!;
      const removedKey = removed.value.source + ':' + removed.taskId;
      if (this.active.get(removedKey) === removed) this.active.delete(removedKey);
    }
  }
  recent(taskId: string = ''): FeedbackIncident[] {
    return this.incidents.filter((item: RetainedIncident): boolean => !taskId || item.taskId === taskId)
      .slice(-5).map((item: RetainedIncident): FeedbackIncident => ({ occurredAt: item.value.occurredAt,
        source: item.value.source, category: item.value.category, code: item.value.code, summary: item.value.summary,
        modelId: item.value.modelId, connected: item.value.connected }));
  }
}
