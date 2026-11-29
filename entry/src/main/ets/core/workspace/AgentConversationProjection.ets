import { acceptAttachmentPrompt, AcceptedAttachmentDraft } from './TaskAttachment';
import { AgentSnapshot, AgentMessage, AgentContentBlock, AgentImageInput, AgentToolDiff } from '../agent/AgentProtocol';
import { ChatMessage, TaskSession, TaskStatus } from './WorkbenchModels';
import { localClockTime } from '../../shared/model/ClockTime';
import { copyAgentWorkspace } from '../agent/AgentWorkspace';

function sameDiff(left?: AgentToolDiff, right?: AgentToolDiff): boolean {
  return left === right || (!!left && !!right && left.path === right.path && left.patch === right.patch &&
    left.added === right.added && left.removed === right.removed && left.truncated === right.truncated);
}
function copyDiff(diff?: AgentToolDiff): AgentToolDiff | undefined {
  return diff ? { path: diff.path, patch: diff.patch, added: diff.added, removed: diff.removed, truncated: diff.truncated } : undefined;
}
function sameImages(left?: AgentImageInput[], right?: AgentImageInput[]): boolean {
  return (left?.length ?? 0) === (right?.length ?? 0) && (left ?? []).every((image: AgentImageInput, index: number): boolean =>
    image.path === right?.[index].path && image.mimeType === right?.[index].mimeType);
}
function sameContent(left: AgentContentBlock[] | undefined, right: AgentContentBlock[] | undefined): boolean {
  if (left === right) return true;
  if (!left || !right || left.length !== right.length) return false;
  return left.every((block: AgentContentBlock, index: number): boolean => {
    const other = right[index];
    return block.type === other.type && block.detailRef === other.detailRef && block.text === other.text && block.toolCallId === other.toolCallId &&
      block.toolName === other.toolName && block.input === other.input && block.output === other.output && block.startedAt === other.startedAt &&
      block.status === other.status && block.mimeType === other.mimeType && block.data === other.data &&
      block.artifactMode === other.artifactMode && sameDiff(block.diff, other.diff);
  });
}

/** Match the final answer, not intermediate thinking/tool output or a bare error. */
function replyHasBody(message: AgentMessage): boolean {
  if (message.status !== 'completed') return false;
  let body = false;
  message.content?.forEach((block: AgentContentBlock) => {
    if (block.type === 'thinking' || block.type === 'toolCall') body = false;
    else if ((block.type === 'text' && block.status !== 'failed' && !!block.text?.trim()) ||
      (block.type === 'image' && !!(block.data || block.detailRef) && /^image\/(png|jpeg|gif|webp)$/.test(block.mimeType ?? ''))) body = true;
  });
  return body;
}
function nextUnreadReply(original: TaskSession, snapshot: AgentSnapshot): string | undefined {
  if (snapshot.history?.after) return original.unreadReplyId;
  const retained = original.unreadReplyId && snapshot.messages.some((message: AgentMessage) => 'agent-' + message.id === original.unreadReplyId) ? original.unreadReplyId : undefined;
  if (snapshot.status !== 'idle' || snapshot.activeRunId) return retained;
  // Match the latest user turn, not an unrelated old stream retained during history sync.
  const turnRunId = snapshot.messages.slice().reverse().find((message: AgentMessage) => message.role === 'user')?.runId;
  let reply: AgentMessage | undefined;
  for (let i = snapshot.messages.length - 1; i >= 0; i--) {
    const message = snapshot.messages[i];
    if (message.role === 'user') break;
    if (turnRunId && message.runId !== turnRunId) continue;
    if (message.text.trim() || message.error || message.content?.some((block: AgentContentBlock) =>
      !!block.text?.trim() || block.type === 'toolCall' || (block.type === 'image' && !!(block.data || block.detailRef)))) { reply = message; break; }
  }
  if (!reply || !replyHasBody(reply)) return retained;
  const id = 'agent-' + reply.id;
  const previous = original.messages.find((message: ChatMessage) => message.id === id);
  if (!previous || previous.status === 'streaming' || (original.agentRunId !== undefined && original.agentRunId === reply.runId) ||
    previous.text !== reply.text || !sameContent(previous.content, reply.content)) return id;
  return retained;
}

/** Never use updatedAt: it changes on every token. Resume of a local run still belongs to its original prompt. */
function runStartedAt(original: TaskSession, snapshot: AgentSnapshot): number | undefined {
  if (snapshot.status !== 'running' || !snapshot.activeRunId) return original.agentRunStartedAt;
  if (original.agentRunId === snapshot.activeRunId && original.agentRunStartedAt !== undefined) return original.agentRunStartedAt;
  const message = original.scope === 'global' ? snapshot.messages.slice().reverse().find((item: AgentMessage) => item.role === 'user') :
    snapshot.messages.find((item: AgentMessage) => item.runId === snapshot.activeRunId);
  const time = message ? Date.parse(message.createdAt) : NaN;
  if (Number.isSafeInteger(time) && time > 0) return time;
  // Compaction has no user message. Observe it once, not once per reconnect/token.
  return Date.now();
}

/** Transport progress is transient; only changed conversation data belongs in the workbench. */
export function projectAgentConversation(original: TaskSession, snapshot: AgentSnapshot, acceptedPrompt: string = ''): TaskSession {
  const source = terminalMessages(snapshot);
  const status: TaskStatus = snapshot.status === 'running' ? 'running' :
    (snapshot.workspace && ['attention', 'review'].includes(snapshot.workspace.state) ? 'waiting' :
      snapshot.status === 'idle' && snapshot.messages.length > 0 ? 'completed' : 'idle');
  // A delayed acceptance from the source must never clear the separately edited local branch preview.
  const accepted: AcceptedAttachmentDraft = original.forkDraft ? { draft: original.draft, attachments: original.attachments ?? [] } :
    acceptAttachmentPrompt(original.draft, original.attachments ?? [], acceptedPrompt);
  const draft = accepted.draft;
  const attachmentsChanged = accepted.attachments.length !== (original.attachments?.length ?? 0);
  const firstPrompt = snapshot.messages.find((message: AgentMessage) => message.role === 'user')?.text ?? acceptedPrompt;
  const title = original.titleSource === 'placeholder' &&
    !original.messages.some((message: ChatMessage) => message.role === 'user') && firstPrompt.trim() ?
    firstPrompt.trim().replace(/\s+/g, ' ').slice(0, 28) : original.title;
  const sameMessages = original.messages.length === source.length &&
    source.every((message: AgentMessage, index: number) => {
      const saved = original.messages[index];
      return saved.id === 'agent-' + message.id && saved.role === (message.role === 'user' ? 'user' : 'assistant') &&
        saved.text === message.text && saved.time === localClockTime(message.createdAt) &&
        saved.runId === message.runId && saved.piEntryId === message.piEntryId && saved.status === message.status && saved.error === message.error &&
        JSON.stringify(saved.turnChanges) === JSON.stringify(message.turnChanges) &&
        sameContent(saved.content, message.content) && sameImages(saved.images, message.images);
    });
  const unreadReplyId = nextUnreadReply(original, snapshot);
  const agentRunId = snapshot.status === 'running' ? snapshot.activeRunId || undefined : undefined;
  const agentRunStartedAt = runStartedAt(original, snapshot);
  const lastMessageAt = projectedMessageAt(source.length > 0 ? source[source.length - 1] : undefined);
  if (!attachmentsChanged && sameMessages && original.status === status && original.draft === draft && original.title === title &&
    original.unreadReplyId === unreadReplyId && original.agentRunId === agentRunId && original.agentRunStartedAt === agentRunStartedAt &&
    original.lastMessageAt === lastMessageAt && (!(snapshot.workspace || original.workspace) || original.directory === snapshot.cwd) && JSON.stringify(original.workspace) === JSON.stringify(copyAgentWorkspace(snapshot.workspace))) return original;
  const messages = sameMessages ? original.messages : source.map((message: AgentMessage): ChatMessage => {
    return { id: 'agent-' + message.id, role: message.role === 'user' ? 'user' : 'assistant', text: message.text,
      time: localClockTime(message.createdAt), runId: message.runId, piEntryId: message.piEntryId, status: message.status, error: message.error, turnChanges: message.turnChanges,
      images: message.images?.map((image: AgentImageInput): AgentImageInput => ({ path: image.path, mimeType: image.mimeType })),
      content: message.content?.map((block: AgentContentBlock): AgentContentBlock => {
        return { type: block.type, detailRef: block.detailRef, text: block.text, toolCallId: block.toolCallId, toolName: block.toolName,
          input: block.input, output: block.output, status: block.status, mimeType: block.mimeType, data: block.data,
          startedAt: block.startedAt, artifactMode: block.artifactMode, diff: copyDiff(block.diff) };
      }) };
  });
  return { id: original.id, scope: original.scope, title, titleSource: title !== original.title ? 'fallback' : original.titleSource, titleRevision: original.titleRevision, hostId: original.hostId, project: original.project,
    projectId: original.projectId, locationId: original.locationId, directory: snapshot.workspace ? snapshot.cwd : original.workspace ? (original.projectDirectory ?? snapshot.cwd) : original.directory,
    projectDirectory: snapshot.workspace ? (original.projectDirectory ?? original.directory) : undefined, workspace: copyAgentWorkspace(snapshot.workspace),
    attachments: original.attachments ? accepted.attachments : undefined,
    forkDraft: original.forkDraft, forkOrigin: original.forkOrigin,
    agent: original.agent, status, draft, messages, reviewed: original.reviewed, unreadReplyId, agentRunId,
    agentRunStartedAt, lastMessageAt, lastSentOrder: original.lastSentOrder, archived: original.archived, pinned: original.pinned };
}

/** The newest projected message decides recent-session order; minute precision matches the shown clock and hides second-level noise. */
function projectedMessageAt(message?: AgentMessage): number | undefined {
  const parsed = message ? Date.parse(message.createdAt) : Number.NaN;
  return Number.isSafeInteger(parsed) && parsed > 0 ? Math.floor(parsed / 60000) * 60000 : undefined;
}

/** A run can fail before producing an assistant entry (for example worker startup).
 * Keep that failure at the loaded tail, never over an unrelated historical page. */
function terminalMessages(snapshot: AgentSnapshot): AgentMessage[] {
  if (!snapshot.lastError || !['failed', 'interrupted'].includes(snapshot.status) || snapshot.history?.after) return snapshot.messages;
  const tail = snapshot.messages[snapshot.messages.length - 1];
  if (!tail) return snapshot.messages;
  for (let index = snapshot.messages.length - 1; index >= 0; index--) {
    const message = snapshot.messages[index];
    if (message.role === 'user' || message.runId !== tail.runId) break;
    if (message.error) return snapshot.messages;
  }
  return snapshot.messages.concat([{ id: 'failure-' + (tail.piEntryId || tail.id), role: 'assistant', text: '', content: [],
    runId: tail.runId, createdAt: snapshot.updatedAt, status: 'failed', error: snapshot.lastError.message }]);
}
