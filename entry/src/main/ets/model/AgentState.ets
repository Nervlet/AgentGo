import { AgentEvent, AgentSnapshot, AgentMessage, AgentApproval } from './AgentProtocol';
export function applyAgentEvent(previous: AgentSnapshot, event: AgentEvent): AgentSnapshot {
  if (event.sessionId !== previous.sessionId || event.seq <= previous.latestSeq) return previous;
  if (!Number.isSafeInteger(event.seq) || event.seq !== previous.latestSeq + 1) throw new Error('远端事件存在缺口，需要重新同步');
  if (!event.data || typeof event.data !== 'object' || Array.isArray(event.data)) throw new Error('远端事件内容无效，需要重新同步');
  const runEvent = event.type.startsWith('run.') || event.type.startsWith('message.') ||
    event.type.startsWith('approval.') || event.type.startsWith('tool.');
  if (runEvent && (typeof event.runId !== 'string' || !event.runId ||
    (event.type === 'run.started' ? previous.activeRunId !== null : previous.activeRunId !== event.runId))) {
    throw new Error('远端运行标识不一致，需要重新同步');
  }
  const messages = previous.messages.map((message: AgentMessage): AgentMessage => {
    return { id: message.id, role: message.role, text: message.text, runId: message.runId, createdAt: message.createdAt };
  });
  let approvals = previous.approvals.slice();
  const next: AgentSnapshot = { sessionId: previous.sessionId, cwd: previous.cwd, projectId: previous.projectId,
    title: previous.title, status: previous.status, activeRunId: previous.activeRunId,
    latestSeq: event.seq, updatedAt: event.time, messages, approvals, lastError: previous.lastError };
  const data = event.data;
  if (event.type === 'run.started') {
    if (typeof data.prompt !== 'string') throw new Error('远端任务内容无效，需要重新同步');
    next.status = 'running'; next.activeRunId = event.runId; next.lastError = undefined; next.approvals = [];
    const id = 'user-' + event.runId;
    if (!messages.some((item: AgentMessage) => item.id === id))
      messages.push({ id, role: 'user', text: data.prompt ?? '', runId: event.runId ?? '', createdAt: event.time });
  } else if (event.type === 'message.delta' || event.type === 'message.completed') {
    if (typeof data.messageId !== 'string' || !data.messageId ||
      (event.type === 'message.delta' ? typeof data.delta !== 'string' : typeof data.text !== 'string')) {
      throw new Error('远端消息内容无效，需要重新同步');
    }
    let message = messages.find((item: AgentMessage) => item.id === data.messageId);
    if (message && (message.runId !== event.runId || message.role !== 'assistant')) throw new Error('远端消息标识冲突，需要重新同步');
    if (!message) {
      message = { id: data.messageId, role: 'assistant', text: '', runId: event.runId ?? '', createdAt: event.time };
      messages.push(message);
    }
    message.text = event.type === 'message.completed' ? (data.text ?? '') : message.text + (data.delta ?? '');
  } else if (event.type === 'approval.requested') {
    if (typeof data.approvalId === 'string' && data.approvalId && typeof data.toolCallId === 'string' && data.toolCallId &&
      typeof data.toolName === 'string' && data.toolName && data.input && typeof data.input === 'object' && !Array.isArray(data.input)) {
      approvals = approvals.filter((item: AgentApproval) => item.approvalId !== data.approvalId);
      approvals.push({ approvalId: data.approvalId, runId: event.runId ?? '', toolCallId: data.toolCallId,
        toolName: data.toolName, input: data.input, createdAt: data.createdAt ?? event.time });
      next.approvals = approvals; next.status = 'waiting_approval';
    } else throw new Error('远端审批内容无效，需要重新同步');
  } else if (event.type === 'approval.resolved') {
    if (typeof data.approvalId !== 'string' || !data.approvalId ||
      (data.decision !== 'allow' && data.decision !== 'deny' && data.decision !== 'cancel')) {
      throw new Error('远端审批结果无效，需要重新同步');
    }
    next.approvals = approvals.filter((item: AgentApproval) => item.approvalId !== data.approvalId);
    if (next.approvals.length === 0 && next.activeRunId) next.status = 'running';
  } else if (event.type === 'run.completed' || event.type === 'run.stopped') {
    next.status = 'idle'; next.activeRunId = null; next.approvals = [];
  } else if (event.type === 'run.failed' || event.type === 'run.interrupted') {
    next.status = event.type === 'run.failed' ? 'failed' : 'interrupted'; next.activeRunId = null; next.approvals = [];
    next.lastError = { code: data.code ?? 'REMOTE_ERROR', message: data.message ?? '远端执行中断' };
  }
  return next;
}
