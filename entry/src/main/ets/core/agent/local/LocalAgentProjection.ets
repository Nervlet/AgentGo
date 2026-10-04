import { AgentSnapshot, AgentMessage } from '../AgentProtocol';
import { LocalHistoryPatch } from './LocalAgentProtocol';

/** Apply committed Pi entries without copying/replacing the loaded transcript on every checkpoint. */
export function applyLocalHistoryPatch(snapshot: AgentSnapshot, patch: LocalHistoryPatch): void {
  if (snapshot.history?.after) {
    snapshot.history = { before: snapshot.history.before, after: snapshot.history.after,
      total: patch.history.total, revision: patch.history.revision };
    return;
  }
  const changes = new Map<string, AgentMessage>();
  patch.messages.forEach((message: AgentMessage) => changes.set(message.id, message));
  const messages = snapshot.messages.filter((message: AgentMessage): boolean =>
    !!message.piEntryId || message.runId !== snapshot.activeRunId).map((message: AgentMessage): AgentMessage => {
      const updated = changes.get(message.id); changes.delete(message.id); return updated ?? message;
    });
  changes.forEach((message: AgentMessage) => messages.push(message));
  snapshot.messages = messages;
  const before = snapshot.history ? snapshot.history.before : patch.history.before;
  snapshot.history = { before, after: undefined, total: before ? undefined : messages.length, revision: patch.history.revision };
}
