export interface AgentModel { provider: string; modelId: string; baseUrl?: string; }
export interface AgentCredential { apiKey: string; }
export interface AgentParams {
  protocolVersion?: number; sessionId?: string; cwd?: string; projectId?: string; title?: string;
  afterSeq?: number; requestId?: string; prompt?: string; model?: AgentModel; credential?: AgentCredential;
  runId?: string; approvalId?: string; decision?: string;
}
export interface AgentError { code: string; message: string; }
export interface AgentMessage { id: string; role: string; text: string; runId: string; createdAt: string; }
export interface AgentApproval {
  approvalId: string; runId: string; toolCallId: string; toolName: string; input: Object; createdAt: string;
}
export interface AgentSnapshot {
  sessionId: string; cwd: string; projectId: string; title: string; status: string;
  activeRunId: string | null; latestSeq: number; updatedAt: string;
  messages: AgentMessage[]; approvals: AgentApproval[]; lastError?: AgentError;
}
export interface AgentPlugin { id: string; name: string; version: string; description: string; enabled: boolean; }
export interface AgentResult {
  sessionId?: string; sdkReady?: boolean;
  protocolVersion?: number; version?: string; capabilities?: string[]; snapshot?: AgentSnapshot;
  accepted?: boolean; duplicate?: boolean; runId?: string; valid?: boolean; checkedAt?: string;
  modelAvailable?: boolean; plugins?: AgentPlugin[];
}
export interface AgentEventData {
  messageId?: string; delta?: string; text?: string; requestId?: string; prompt?: string; model?: AgentModel;
  toolCallId?: string; toolName?: string; input?: Object; approvalId?: string; createdAt?: string;
  decision?: string; code?: string; message?: string; reason?: string; isError?: boolean;
}
export interface AgentEvent { sessionId: string; runId: string | null; seq: number; type: string; time: string; data: AgentEventData; }
export interface AgentEnvelope { v: number; id?: string; result?: AgentResult; error?: AgentError; event?: AgentEvent; }
export interface AgentRequest { v: number; id: string; method: string; params: AgentParams; }
