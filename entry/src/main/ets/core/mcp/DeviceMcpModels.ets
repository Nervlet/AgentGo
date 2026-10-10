import { McpServerInfo, McpServerDraft } from './McpService';

export interface DeviceMcpServer extends McpServerInfo {
  transport: string;
  command: string;
  argumentsJson: string;
  hasEnvironment: boolean;
  editable: boolean;
}
/** Private management reply; never include it in an Agent-facing result. */
export interface DeviceMcpSecrets { token: string; environmentJson: string; }
export interface DeviceMcpDraft extends McpServerDraft {
  transport: string;
  command?: string;
  argumentsJson?: string;
  environmentJson?: string;
  clearEnvironment?: boolean;
}
