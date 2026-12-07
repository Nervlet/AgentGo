import { ApplicationForkArgs } from '../../application/ApplicationForks';
import { IntegrationToolArgs } from '../../application/ApplicationIntegrations';
import { ConfigurationArgs } from '../../application/ApplicationConfiguration';
import { ApplicationSessionArgs } from '../../application/ApplicationSessions';
import { ApplicationWorkspaceArgs } from '../../application/ApplicationWorkspace';
import { McpServerInfo } from '../../mcp/McpService';
import { AgentEventData, AgentModel, AgentMessage, AgentHistory, AgentNavigation, AgentDetail, SideChatTurn, SideChatPassage } from '../AgentProtocol';
import { LocalStorageRequest } from './LocalDurableStorage';
import { LocalBrowserAction } from '../../browser/LocalBrowserRuntime';
export interface AppToolArgs extends IntegrationToolArgs, ConfigurationArgs, ApplicationSessionArgs, ApplicationWorkspaceArgs, ApplicationForkArgs {
  toolName?: string; argumentsJson?: string;
  hostname?: string; username?: string; port?: number; authentication?: string;
  baselineName?: string; confirmed?: boolean;
  oldText?: string; newText?: string; searchContent?: boolean;
  group?: string; delivery?: string; command?: string; timeoutSeconds?: number; jobId?: string; jobIds?: string[];
  action?: LocalBrowserAction;
  content?: string;
  projectId?: string; title?: string; archived?: boolean; pinned?: boolean;
  modelId?: string; thinkingLevel?: string; fastMode?: boolean; directory?: string; query?: string;
}
export interface LocalAgentPacket extends LocalStorageRequest {
  kind: string; taskId?: string; runId?: string; id?: string; type?: string; data?: AgentEventData;
  title?: string | null; suggestion?: string | null; sideAnswer?: string | null; context?: string; toolCallId?: string; name?: string; args?: AppToolArgs; result?: string; error?: boolean; serverId?: string; expectedRevision?: string;
  url?: string; method?: string; headers?: Record<string, string>; body?: string;
}
export interface LocalToolReceipt { id: string; state: 'started' | 'completed'; result?: string; error?: boolean; }
export interface LocalResume { recovery?: 'continue' | 'retry'; recoveryRevision?: string; replaceEntryId?: string; preserveDraft?: boolean; originRunId: string; prompt: string; paused: boolean; }
export interface LocalAgentRecord {
  taskId: string; receipts: LocalToolReceipt[]; resume?: LocalResume; abortPending?: boolean; durableReady?: boolean;
}
export interface LocalExecutionState { status: string; requestStatus?: string; reason?: string; }
export interface LocalHistoryPatch { messages: AgentMessage[]; history: AgentHistory; execution: LocalExecutionState; sideMessages?: SideChatPassage[]; }
export interface LocalDurableView {
  accountId: string; provider: string; modelId: string; thinkingLevel: string; fastMode?: boolean;
  messages?: AgentMessage[]; history?: AgentHistory; navigation?: AgentNavigation; detail?: AgentDetail; sideMessages?: SideChatPassage[];
  execution: LocalExecutionState; retiredReceipts: string[];
}
export interface LocalViewQuery {
  direction?: 'before' | 'after' | 'latest' | 'around'; cursor?: string; entryId?: string; navigation?: boolean; offset?: number; stopOnly?: boolean;
  detailRef?: string; field?: string; limit?: number;
}
export interface LocalAgentCommand extends LocalViewQuery {
  recovery?: 'continue' | 'retry'; recoveryRevision?: string;
  replaceEntryId?: string;
  kind: string; taskId: string; runId: string; prompt?: string; context?: string; selection?: AgentModel; sideTurns?: SideChatTurn[];
  mcpServers?: McpServerInfo[]; title?: string; suggestPrompt?: boolean; credentialReference?: string; machineInstructions?: string; resume?: boolean;
  localShellAvailable?: boolean; localBrowserAvailable?: boolean; restoredBrowser?: boolean;
  allowedModelProviders?: string[];
  requestId?: string; abortPrevious?: boolean; accountId?: string; receiptIds?: string[];
  id?: string; result?: string; error?: string; status?: number; headers?: Record<string, string>; data?: string;
}
export const LOCAL_WORKSPACE_SHELL_TOOL: string = 'local_shell';
export interface LocalShellExecutor {
  available(): boolean;
  execute(args: AppToolArgs, active: () => boolean): Promise<string>;
}
export type LocalToolExecutor = (name: string, args: AppToolArgs, sourceId: string, operationId?: string) => Promise<string>;
