import { AgentEventData, AgentModel, AgentSnapshot } from '../AgentProtocol';
export interface AppToolArgs {
  targetId?: string; pluginId?: string; enabled?: boolean; mode?: string; subscriptionUrl?: string; subscriptionContent?: string; reuseLocalSubscription?: boolean;
  expectedRevision?: string; node?: string; content?: string;
  projectId?: string; sessionId?: string; title?: string; prompt?: string; archived?: boolean; pinned?: boolean;
  accountId?: string; modelId?: string; thinkingLevel?: string; hostId?: string; directory?: string;
  theme?: string; accent?: string; fontSize?: number; terminalFontSize?: number; limit?: number; offset?: number; query?: string;
}
export interface LocalAgentPacket {
  kind: string; taskId?: string; runId?: string; id?: string; type?: string; data?: AgentEventData;
  title?: string | null; context?: string; toolCallId?: string; name?: string; args?: AppToolArgs;
  url?: string; method?: string; headers?: Record<string, string>; body?: string;
}
export interface LocalToolReceipt { id: string; state: 'started' | 'completed'; result?: string; }
export interface LocalAgentRecord {
  version: number; taskId: string; accountId: string; modelId: string; thinkingLevel: string;
  context: string; snapshot: AgentSnapshot; receipts: LocalToolReceipt[];
}
export interface LocalAgentCommand {
  kind: string; taskId: string; runId: string; prompt?: string; context?: string; selection?: AgentModel;
  title?: string; credentialReference?: string; machineInstructions?: string;
  id?: string; result?: string; error?: string; status?: number; headers?: Record<string, string>; data?: string;
}
export type LocalToolExecutor = (name: string, args: AppToolArgs, sourceId: string) => Promise<string>;
