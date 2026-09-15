export interface AgentModelConfig {
  region?: string; azureDeployment?: string; azureApiVersion?: string;
  cloudflareAccountId?: string; cloudflareGatewayId?: string;
}
export interface AgentModel { provider: string; modelId: string; baseUrl?: string; thinkingLevel?: string; config?: AgentModelConfig; }
export interface AgentCredential { apiKey: string; }
export interface AgentParams {
  protocolVersion?: number; sessionId?: string; cwd?: string; projectId?: string; title?: string;
  afterSeq?: number; requestId?: string; prompt?: string; model?: AgentModel; credential?: AgentCredential;
  runId?: string;
}
export interface AgentError { code: string; message: string; }
export type AgentMessageStatus = 'streaming' | 'completed' | 'failed' | 'interrupted';
export interface AgentContentBlock {
  type: 'text' | 'thinking' | 'toolCall' | 'image';
  text?: string; toolCallId?: string; toolName?: string; input?: string; output?: string;
  status?: 'running' | 'completed' | 'failed' | 'interrupted'; mimeType?: string; data?: string;
}
export interface AgentMessage {
  id: string; role: string; text: string; runId: string; createdAt: string;
  content?: AgentContentBlock[]; status?: AgentMessageStatus; error?: string;
}
export interface AgentSnapshot {
  sessionId: string; cwd: string; projectId: string; title: string; status: string;
  activeRunId: string | null; latestSeq: number; updatedAt: string;
  messages: AgentMessage[]; lastError?: AgentError;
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
  contentIndex?: number; contentType?: 'text' | 'thinking'; content?: AgentContentBlock[];
  status?: AgentMessageStatus; error?: string;
  toolCallId?: string; toolName?: string; input?: Object;
  code?: string; message?: string; reason?: string; isError?: boolean;
}
export interface AgentEvent { sessionId: string; runId: string | null; seq: number; type: string; time: string; data: AgentEventData; }
export interface AgentEnvelope { v: number; id?: string; result?: AgentResult; error?: AgentError; event?: AgentEvent; }
export interface AgentRequest { v: number; id: string; method: string; params: AgentParams; }
