import { McpServerInfo } from '../../mcp/McpService';
import { AgentEventData, AgentModel, AgentSnapshot } from '../AgentProtocol';
import { LocalStorageRequest } from './LocalDurableStorage';
export interface AppToolArgs {
  path?: string; oldText?: string; newText?: string; searchContent?: boolean;
  serverId?: string; name?: string; url?: string;
  group?: string; kind?: string; delivery?: string; command?: string; timeoutSeconds?: number; jobId?: string; jobIds?: string[];
  targetId?: string; pluginId?: string; enabled?: boolean; mode?: string; subscriptionUrl?: string; subscriptionContent?: string; reuseLocalSubscription?: boolean;
  expectedRevision?: string; node?: string; content?: string;
  projectId?: string; sessionId?: string; title?: string; prompt?: string; archived?: boolean; pinned?: boolean;
  accountId?: string; modelId?: string; thinkingLevel?: string; hostId?: string; directory?: string;
  theme?: string; accent?: string; fontSize?: number; terminalFontSize?: number; limit?: number; offset?: number; query?: string;
}
export interface LocalAgentPacket extends LocalStorageRequest {
  kind: string; taskId?: string; runId?: string; id?: string; type?: string; data?: AgentEventData;
  title?: string | null; context?: string; toolCallId?: string; name?: string; args?: AppToolArgs; result?: string; error?: boolean; serverId?: string; expectedRevision?: string;
  url?: string; method?: string; headers?: Record<string, string>; body?: string;
}
export interface LocalToolReceipt { id: string; kind?: string; state: 'started' | 'completed'; result?: string; error?: boolean; serverId?: string; expectedRevision?: string; }
export interface LocalResume { originRunId: string; prompt: string; paused: boolean; }
export interface LocalAgentRecord {
  version: number; taskId: string; accountId: string; modelId: string; thinkingLevel: string;
  snapshot: AgentSnapshot; receipts: LocalToolReceipt[]; resume?: LocalResume; abortPending?: boolean; durableReady?: boolean;
}
export interface LocalAgentCommand {
  kind: string; taskId: string; runId: string; prompt?: string; context?: string; selection?: AgentModel;
  mcpServers?: McpServerInfo[]; title?: string; credentialReference?: string; machineInstructions?: string; resume?: boolean;
  requestId?: string; abortPrevious?: boolean;
  id?: string; result?: string; error?: string; status?: number; headers?: Record<string, string>; data?: string;
}
export type LocalToolExecutor = (name: string, args: AppToolArgs, sourceId: string, operationId?: string) => Promise<string>;
