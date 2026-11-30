export interface CuratedPluginConfig { enabled: boolean; noSandbox?: boolean; }
export interface CuratedPluginBlocker { sessionId: string; title: string; }
export interface CuratedPluginFailure { id: string; code: string; stage: string; occurredAt: number; platform: string; }
export interface CuratedPluginState {
  id: string; enabled: boolean; revision: string; installed: boolean;
  noSandbox: boolean; rootUser: boolean; state: string; message: string;
  blockingSessions: CuratedPluginBlocker[];
  failure?: CuratedPluginFailure;
}
export interface CuratedToolDefinition { name: string; description: string; parameters: string; }
export interface CuratedToolJob { jobId: string; state: string; resultJson?: string; message?: string; }
export function isCuratedPlugin(id: string): boolean { return id === 'web-access' || id === 'agent-browser'; }
