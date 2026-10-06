import { McpServerInfo } from '../../mcp/McpService';
import { AgentEventData, AgentModel, AgentMessage, AgentHistory, AgentNavigation, AgentDetail } from '../AgentProtocol';
import { LocalStorageRequest } from './LocalDurableStorage';
export interface AppToolArgs {
  toolName?: string; argumentsJson?: string;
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
export interface LocalToolReceipt { id: string; state: 'started' | 'completed'; result?: string; error?: boolean; }
export interface LocalResume { replaceEntryId?: string; preserveDraft?: boolean; originRunId: string; prompt: string; paused: boolean; }
export interface LocalAgentRecord {
  taskId: string; receipts: LocalToolReceipt[]; resume?: LocalResume; abortPending?: boolean; durableReady?: boolean;
}
export interface LocalExecutionState { status: string; requestStatus?: string; reason?: string; }
export interface LocalHistoryPatch { messages: AgentMessage[]; history: AgentHistory; execution: LocalExecutionState; }
export interface LocalDurableView {
  accountId: string; provider: string; modelId: string; thinkingLevel: string;
  messages?: AgentMessage[]; history?: AgentHistory; navigation?: AgentNavigation; detail?: AgentDetail;
  execution: LocalExecutionState; retiredReceipts: string[];
}
export interface LocalViewQuery {
  direction?: 'before' | 'after' | 'latest' | 'around'; cursor?: string; entryId?: string; navigation?: boolean; offset?: number; stopOnly?: boolean;
  detailRef?: string; field?: string; limit?: number;
}
export interface LocalAgentCommand extends LocalViewQuery {
  replaceEntryId?: string;
  kind: string; taskId: string; runId: string; prompt?: string; context?: string; selection?: AgentModel;
  mcpServers?: McpServerInfo[]; title?: string; credentialReference?: string; machineInstructions?: string; resume?: boolean;
  requestId?: string; abortPrevious?: boolean; accountId?: string; receiptIds?: string[];
  id?: string; result?: string; error?: string; status?: number; headers?: Record<string, string>; data?: string;
}
export type LocalToolExecutor = (name: string, args: AppToolArgs, sourceId: string, operationId?: string) => Promise<string>;
