import { acceptAttachmentPrompt, AcceptedAttachmentDraft } from '../../../core/workspace/TaskAttachment';
import { AgentSnapshot, AgentMessage, AgentContentBlock, AgentImageInput, AgentToolDiff } from '../../../core/agent/AgentProtocol';
import { ChatMessage, TaskSession, TaskStatus } from '../../../core/workspace/WorkbenchModels';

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
    return block.type === other.type && block.text === other.text && block.toolCallId === other.toolCallId &&
      block.toolName === other.toolName && block.input === other.input && block.output === other.output &&
      block.status === other.status && block.mimeType === other.mimeType && block.data === other.data && sameDiff(block.diff, other.diff);
  });
}

/** Transport progress is transient; only changed conversation data belongs in the workbench. */
export function projectAgentConversation(original: TaskSession, snapshot: AgentSnapshot, acceptedPrompt: string = ''): TaskSession {
  const local = original.messages.filter((message: ChatMessage) => !message.id.startsWith('agent-'));
  const status: TaskStatus = snapshot.status === 'running' ? 'running' :
    (snapshot.status === 'idle' && snapshot.messages.length > 0 ? 'completed' : 'idle');
  // A delayed acceptance from the source must never clear the separately edited local branch preview.
  const accepted: AcceptedAttachmentDraft = original.forkDraft ? { draft: original.draft, attachments: original.attachments ?? [] } :
    acceptAttachmentPrompt(original.draft, original.attachments ?? [], acceptedPrompt);
  const draft = accepted.draft;
  const attachmentsChanged = accepted.attachments.length !== (original.attachments?.length ?? 0);
  const firstPrompt = snapshot.messages.find((message: AgentMessage) => message.role === 'user')?.text ?? acceptedPrompt;
  const title = original.titleSource !== 'manual' && ['新会话', '新任务', 'SSH 终端'].includes(original.title) &&
    !original.messages.some((message: ChatMessage) => message.role === 'user') && firstPrompt.trim() ?
    firstPrompt.trim().replace(/\s+/g, ' ').slice(0, 28) : original.title;
  const sameMessages = original.messages.length === local.length + snapshot.messages.length &&
    local.every((message: ChatMessage, index: number) => original.messages[index] === message) &&
    snapshot.messages.every((message: AgentMessage, index: number) => {
      const saved = original.messages[local.length + index];
      return saved.id === 'agent-' + message.id && saved.role === (message.role === 'user' ? 'user' : 'assistant') &&
        saved.text === message.text && saved.time === message.createdAt.slice(11, 16) &&
        saved.runId === message.runId && saved.piEntryId === message.piEntryId && saved.status === message.status && saved.error === message.error &&
        sameContent(saved.content, message.content) && sameImages(saved.images, message.images);
    });
  if (!attachmentsChanged && sameMessages && original.status === status && original.draft === draft && original.title === title) return original;
  const messages = sameMessages ? original.messages : local.concat(snapshot.messages.map((message: AgentMessage): ChatMessage => {
    return { id: 'agent-' + message.id, role: message.role === 'user' ? 'user' : 'assistant', text: message.text,
      time: message.createdAt.slice(11, 16), runId: message.runId, piEntryId: message.piEntryId, status: message.status, error: message.error,
      images: message.images?.map((image: AgentImageInput): AgentImageInput => ({ path: image.path, mimeType: image.mimeType })),
      content: message.content?.map((block: AgentContentBlock): AgentContentBlock => {
        return { type: block.type, text: block.text, toolCallId: block.toolCallId, toolName: block.toolName,
          input: block.input, output: block.output, status: block.status, mimeType: block.mimeType, data: block.data, diff: copyDiff(block.diff) };
      }) };
  }));
  return { id: original.id, scope: original.scope, title, titleSource: title !== original.title ? 'fallback' : original.titleSource, titleRevision: original.titleRevision, hostId: original.hostId, project: original.project,
    projectId: original.projectId, locationId: original.locationId, directory: original.directory,
    attachments: original.attachments ? accepted.attachments : undefined,
    forkDraft: original.forkDraft, forkOrigin: original.forkOrigin,
    agent: original.agent, status, draft, messages, reviewed: original.reviewed, archived: original.archived, pinned: original.pinned };
}
