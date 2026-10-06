export interface CuratedPluginConfig { enabled: boolean; noSandbox?: boolean; }
export interface CuratedPluginState {
  id: string; enabled: boolean; revision: string; version: string; upstreamVersion: string;
  availableVersion: string; updateAvailable: boolean; compatible: boolean; checkedAt: number;
  noSandbox: boolean; rootUser: boolean; state: string; message: string; releaseNotes: string;
}
export interface CuratedToolDefinition { name: string; description: string; parameters: string; }
export interface CuratedToolJob { jobId: string; state: string; resultJson?: string; message?: string; }
export function isCuratedPlugin(id: string): boolean { return id === 'web-access' || id === 'browser-use'; }
