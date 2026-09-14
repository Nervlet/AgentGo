import { acceptAttachmentPrompt } from '../../../core/workspace/TaskAttachment';
import { AgentSnapshot, AgentMessage, AgentContentBlock } from '../../../core/agent/AgentProtocol';
import { ChatMessage, TaskSession, TaskStatus } from '../../../core/workspace/WorkbenchModels';

function sameContent(left: AgentContentBlock[] | undefined, right: AgentContentBlock[] | undefined): boolean {
  if (left === right) return true;
  if (!left || !right || left.length !== right.length) return false;
  return left.every((block: AgentContentBlock, index: number): boolean => {
    const other = right[index];
    return block.type === other.type && block.text === other.text && block.toolCallId === other.toolCallId &&
      block.toolName === other.toolName && block.input === other.input && block.output === other.output &&
      block.status === other.status && block.mimeType === other.mimeType && block.data === other.data;
  });
}

/** Transport progress is transient; only changed conversation data belongs in the workbench. */
export function projectAgentConversation(original: TaskSession, snapshot: AgentSnapshot, acceptedPrompt: string = ''): TaskSession {
  const local = original.messages.filter((message: ChatMessage) => !message.id.startsWith('agent-'));
  const status: TaskStatus = snapshot.status === 'running' ? 'running' :
    (snapshot.status === 'idle' && snapshot.messages.length > 0 ? 'completed' : 'idle');
  const accepted = acceptAttachmentPrompt(original.draft, original.attachments ?? [], acceptedPrompt);
  const draft = accepted.draft;
  const attachmentsChanged = accepted.attachments.length !== (original.attachments?.length ?? 0);
  const firstPrompt = snapshot.messages.find((message: AgentMessage) => message.role === 'user')?.text ?? acceptedPrompt;
  const title = ['新会话', '新任务', 'SSH 终端'].includes(original.title) &&
    !original.messages.some((message: ChatMessage) => message.role === 'user') && firstPrompt.trim() ?
    firstPrompt.trim().replace(/\s+/g, ' ').slice(0, 28) : original.title;
  const sameMessages = original.messages.length === local.length + snapshot.messages.length &&
    local.every((message: ChatMessage, index: number) => original.messages[index] === message) &&
    snapshot.messages.every((message: AgentMessage, index: number) => {
      const saved = original.messages[local.length + index];
      return saved.id === 'agent-' + message.id && saved.role === (message.role === 'user' ? 'user' : 'assistant') &&
        saved.text === message.text && saved.time === message.createdAt.slice(11, 16) &&
        saved.runId === message.runId && saved.status === message.status && saved.error === message.error &&
        sameContent(saved.content, message.content);
    });
  if (!attachmentsChanged && sameMessages && original.status === status && original.draft === draft && original.title === title) return original;
  const messages = sameMessages ? original.messages : local.concat(snapshot.messages.map((message: AgentMessage): ChatMessage => {
    return { id: 'agent-' + message.id, role: message.role === 'user' ? 'user' : 'assistant', text: message.text,
      time: message.createdAt.slice(11, 16), runId: message.runId, status: message.status, error: message.error,
      content: message.content?.map((block: AgentContentBlock): AgentContentBlock => {
        return { type: block.type, text: block.text, toolCallId: block.toolCallId, toolName: block.toolName,
          input: block.input, output: block.output, status: block.status, mimeType: block.mimeType, data: block.data };
      }) };
  }));
  return { id: original.id, title, hostId: original.hostId, project: original.project,
    projectId: original.projectId, locationId: original.locationId, directory: original.directory,
    attachments: original.attachments ? accepted.attachments : undefined,
    agent: original.agent, status, draft, messages, reviewed: original.reviewed, archived: original.archived };
}
