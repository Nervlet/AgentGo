import { McpServerInfo, McpServerDraft } from './McpService';

export interface DeviceMcpServer extends McpServerInfo {
  transport: string;
  command: string;
  argumentsJson: string;
  hasEnvironment: boolean;
  editable: boolean;
}
export interface DeviceMcpDraft extends McpServerDraft {
  transport: string;
  command?: string;
  argumentsJson?: string;
  environmentJson?: string;
  clearEnvironment?: boolean;
}
