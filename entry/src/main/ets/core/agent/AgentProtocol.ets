import { LocalBrowserReply, LocalBrowserRequest } from '../browser/LocalBrowserRuntime';
import { DeviceMcpServer, DeviceMcpDraft, DeviceMcpSecrets } from '../mcp/DeviceMcpModels';
import { ApplicationJobOutput } from '../application/ApplicationJobModels';
import { NetworkProxyPatch } from '../network/NetworkProxyModels';
import { CuratedPluginConfig, CuratedPluginState, CuratedToolDefinition, CuratedToolJob } from '../plugins/CuratedPluginModels';
export interface AgentImageInput { path: string; mimeType: string; }
export interface AgentWorkspace {
  mode: 'worktree'; sourceCwd: string; sourceRoot: string; root: string; branch: string; targetBranch: string;
  baseCommit: string; autoMerge: boolean; state: string; message: string; lastCommit?: string; lastAction?: string;
}
export interface AgentWorkspaceInfo { cwd: string; git: boolean; root: string; branch: string; head: string; dirty: boolean; }
export interface AgentGitPreview { cwd: string; files: string[]; ignoreText: string; revision: string; }
export interface AgentToolDiff { path: string; patch: string; added: number; removed: number; truncated: boolean; }
export interface AgentFileChange { path: string; previousPath: string; status: string; added: number; removed: number; binary: boolean; }
export interface AgentTurnChanges {
  turnId: string; root: string; state: 'running' | 'completed' | 'unavailable'; fileCount: number; files: AgentFileChange[]; error?: string;
  nextOffset?: number; hasMore?: boolean;
  path?: string; patch?: string; truncated?: boolean;
}
export interface AgentResource { id: string; kind: 'skill' | 'prompt'; name: string; description: string; path: string; command: string; }
export interface AgentModelConfig {
  region?: string; azureDeployment?: string; azureApiVersion?: string;
  cloudflareAccountId?: string; cloudflareGatewayId?: string;
}
export interface AgentModel {
  provider: string; modelId: string; accountSubject?: string; baseUrl?: string;
  thinkingLevel?: string; fastMode?: boolean; config?: AgentModelConfig;
}
export interface SideChatTurn { question: string; answer: string; }
export interface SideChatPassage { role: string; text: string; }
export interface AgentCredential { apiKey: string; authType?: 'oauth'; accountId?: string; expiresAt?: number; }
export interface AgentParams {
  recoverySeq?: number; modelRevision?: number; proxyRevision?: number;
  workspaceMode?: 'worktree' | 'current'; autoMerge?: boolean; ignoreText?: string; files?: string[];
  turnId?: string; path?: string;
  mcpDraft?: DeviceMcpDraft; mcpServerId?: string;
  replaceEntryId?: string;
  jobId?: string; command?: string; timeoutSeconds?: number; offset?: number; limit?: number;
  inspect?: boolean; maintenance?: boolean; expectedPid?: number; targetVersion?: string;
  apiVersion?: number; protocolVersion?: number; sessionId?: string; cwd?: string; projectId?: string; title?: string; titleRevision?: number;
  before?: string; after?: string; around?: string; revision?: string; detailRef?: string; field?: string;
  requestId?: string; prompt?: string; model?: AgentModel; credential?: AgentCredential; sideTurns?: SideChatTurn[];
  runId?: string; mode?: 'steer' | 'followUp'; customInstructions?: string;
  sourceSessionId?: string; targetSessionId?: string; messageId?: string; images?: AgentImageInput[];
  pluginId?: string; config?: NetworkProxyPatch; node?: string;
  curatedConfig?: CuratedPluginConfig; toolName?: string; argumentsJson?: string; leaseActive?: boolean;
  localBrowser?: boolean; browserReply?: LocalBrowserReply;
}
export interface AgentError { code: string; message: string; }
export type AgentMessageStatus = 'streaming' | 'completed' | 'failed' | 'interrupted';
export interface AgentContentBlock {
  type: 'text' | 'thinking' | 'toolCall' | 'image';
  detailRef?: string;
  text?: string; toolCallId?: string; toolName?: string; input?: string; output?: string; diff?: AgentToolDiff;
  status?: 'running' | 'completed' | 'failed' | 'interrupted'; mimeType?: string; data?: string;
  artifactMode?: 'result' | 'action';
  /** UTC ISO time when this step started on the machine that ran it; replayed native history may omit it. */
  startedAt?: string;
}
export interface AgentMessage {
  turnChanges?: AgentTurnChanges;
  id: string; role: string; text: string; runId: string; createdAt: string;
  content?: AgentContentBlock[]; status?: AgentMessageStatus; error?: string; piEntryId?: string; images?: AgentImageInput[];
}
export type AgentQueueMode = 'steer' | 'followUp';
export interface AgentQueuedMessage {
  requestId: string; runId: string; mode: AgentQueueMode; prompt: string;
  status: 'queued' | 'delivered' | 'cancelled' | 'failed' | 'interrupted' | 'sending' | 'unknown';
  messageId?: string; error?: string; images?: AgentImageInput[];
}
export interface AgentTokenUsage { input: number; output: number; cacheRead: number; cacheWrite: number; total: number; }
export interface AgentContextUsage { tokens: number | null; contextWindow: number; percent: number | null; }
export interface AgentUsage { tokens: AgentTokenUsage; cost: number; contextUsage?: AgentContextUsage; }
export interface AgentActivity {
  type: 'idle' | 'compacting' | 'retrying'; attempt?: number; maxAttempts?: number; delayMs?: number;
  message?: string; summary?: string; tokensBefore?: number; tokensAfter?: number;
}
/** Cursor-only stores may omit total instead of scanning the whole transcript to count it. */
export interface AgentHistory { before?: string; after?: string; total?: number; revision?: string; }
export interface AgentNavigationEntry {
  piEntryId: string; messageIndex: number; role: 'user' | 'assistant'; text: string; preview: string; createdAt: string;
}
export interface AgentNavigation {
  revision: string; total: number; anchors: AgentNavigationEntry[]; nextOffset: number; hasMore: boolean;
}
export interface AgentDetail { detailRef: string; field: string; text: string; nextOffset: number; hasMore: boolean; diff?: AgentToolDiff; mimeType?: string; }
export interface AgentSnapshot {
  workspace?: AgentWorkspace;
  model?: AgentModel; modelRevision?: number; activeModel?: AgentModel;
  sessionId: string; cwd: string; projectId: string; title: string; titleRevision?: number; status: string;
  activeRunId: string | null; latestSeq: number; updatedAt: string;
  history?: AgentHistory; messages: AgentMessage[]; lastError?: AgentError; queue?: AgentQueuedMessage[]; usage?: AgentUsage; activity?: AgentActivity;
}
export interface AgentRuntimeUpdateStatus {
  targetVersion?: string;
  blockedSessions: AgentSessionSummary[];
  commandJobs: number; pluginBusy: boolean; admissions: number;
}
export interface AgentSessionSummary { sessionId: string; title: string; activeRunId?: string | null; status?: string; }
export interface AgentPlugin { id: string; name: string; version: string; description: string; enabled: boolean; }
export interface AgentProxyNode { name: string; type: string; delay?: number; }
export interface AgentResult {
  proxyRevision?: number; mode?: string; hasSubscriptionUrl?: boolean; hasSubscriptionContent?: boolean;
  runtimeUpdate?: AgentRuntimeUpdateStatus; sessions?: AgentSessionSummary[];
  workspaceInfo?: AgentWorkspaceInfo; gitPreview?: AgentGitPreview;
  changes?: AgentTurnChanges;
  mcpServers?: DeviceMcpServer[]; mcpServer?: DeviceMcpServer; mcpSecrets?: DeviceMcpSecrets; removed?: boolean;
  steered?: boolean;
  curatedPlugin?: CuratedPluginState; pluginTools?: CuratedToolDefinition[]; pluginJob?: CuratedToolJob;
  messages?: AgentMessage[]; history?: AgentHistory; navigation?: AgentNavigation; detail?: AgentDetail;
  commandJob?: ApplicationJobOutput; delegatedRun?: ApplicationJobOutput; cwd?: string;
  sideAnswer?: string | null;
  title?: string | null; suggestion?: string | null; updated?: boolean; deleted?: boolean; sessionId?: string; sdkReady?: boolean; resources?: AgentResource[];
  pid?: number; inspectionOnly?: boolean;
  apiVersion?: number; protocolVersion?: number; version?: string; runtimeSha256?: string; capabilities?: string[]; snapshot?: AgentSnapshot;
  stopping?: boolean;
  accepted?: boolean; duplicate?: boolean; runId?: string; valid?: boolean; checkedAt?: string;
  modelAvailable?: boolean; plugins?: AgentPlugin[]; requestId?: string; requested?: boolean; kind?: string; status?: string; draft?: string;
  enabled?: boolean; coreAvailable?: boolean; configured?: boolean; selectedNode?: string;
  nodes?: AgentProxyNode[]; updatedAt?: number; message?: string; node?: string; delay?: number; ok?: boolean;
}
export interface AgentEventData {
  workspace?: AgentWorkspace; cwd?: string; workspaceMode?: 'worktree' | 'current';
  replaceEntryId?: string;
  title?: string; titleRevision?: number; messages?: AgentMessage[]; history?: AgentHistory; modelRevision?: number;
  messageId?: string; delta?: string; text?: string; requestId?: string; prompt?: string; model?: AgentModel;
  contentIndex?: number; contentType?: 'text' | 'thinking'; content?: AgentContentBlock[];
  status?: AgentMessageStatus; error?: string;
  toolCallId?: string; toolName?: string; input?: Object; diff?: AgentToolDiff; images?: AgentImageInput[];
  code?: string; message?: string; reason?: string; isError?: boolean; operation?: string; piEntryId?: string;
  queue?: AgentQueuedMessage[]; usage?: AgentUsage; activity?: AgentActivity;
}
export interface AgentEvent { sessionId: string; runId: string | null; seq: number; type: string; time: string; data: AgentEventData; }
export interface AgentEnvelope {
  v: number; id?: string; result?: AgentResult; error?: AgentError; event?: AgentEvent; browser?: LocalBrowserRequest;
}
export interface AgentRequest { v: number; id: string; method: string; params: AgentParams; }
