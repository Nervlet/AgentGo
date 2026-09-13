import { AgentSnapshot, AgentMessage } from './AgentProtocol';
import { ChatMessage, TaskSession, TaskStatus } from './WorkbenchModels';

/** Transport progress is transient; only changed conversation data belongs in the workbench. */
export function projectAgentConversation(original: TaskSession, snapshot: AgentSnapshot, acceptedPrompt: string = ''): TaskSession {
  const local = original.messages.filter((message: ChatMessage) => !message.id.startsWith('agent-'));
  const status: TaskStatus = snapshot.status === 'running' ? 'running' :
    (snapshot.status === 'waiting_approval' ? 'waiting' :
      (snapshot.status === 'idle' && snapshot.messages.length > 0 ? 'completed' : 'idle'));
  const approval = snapshot.approvals.length > 0 ? 'pending' : 'none';
  const draft = acceptedPrompt && original.draft.trim() === acceptedPrompt ? '' : original.draft;
  const sameMessages = original.messages.length === local.length + snapshot.messages.length &&
    local.every((message: ChatMessage, index: number) => original.messages[index] === message) &&
    snapshot.messages.every((message: AgentMessage, index: number) => {
      const saved = original.messages[local.length + index];
      return saved.id === 'agent-' + message.id && saved.role === (message.role === 'user' ? 'user' : 'assistant') &&
        saved.text === message.text && saved.time === message.createdAt.slice(11, 16);
    });
  if (sameMessages && original.status === status && original.approval === approval && original.draft === draft) return original;
  const messages = sameMessages ? original.messages : local.concat(snapshot.messages.map((message: AgentMessage): ChatMessage => {
    return { id: 'agent-' + message.id, role: message.role === 'user' ? 'user' : 'assistant', text: message.text, time: message.createdAt.slice(11, 16) };
  }));
  return { id: original.id, title: original.title, hostId: original.hostId, project: original.project,
    projectId: original.projectId, locationId: original.locationId, directory: original.directory,
    agent: original.agent, status, draft, messages, approval, reviewed: original.reviewed, archived: original.archived };
}
