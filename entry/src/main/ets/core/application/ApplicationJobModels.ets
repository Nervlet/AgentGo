import { AppToolArgs } from '../agent/local/LocalAgentProtocol';
export type ApplicationJobStatus = 'queued' | 'preparing' | 'running' | 'cancel_requested' | 'completed' | 'failed' | 'cancelled' | 'interrupted' | 'unknown';
export interface ApplicationJob {
  id: string; kind: 'command' | 'delegate'; sourceId: string; operationId: string; hostId: string; targetKey: string;
  args?: AppToolArgs; accepted?: boolean; queueOrder?: number; sessionId?: string; projectId?: string; runId?: string; status: ApplicationJobStatus; sent: boolean;
  cancelRequested: boolean; createdAt: string; updatedAt: string; error: string;
}
export interface ApplicationJobOutput {
  jobId?: string; sessionId?: string; runId?: string; status: ApplicationJobStatus; cwd?: string;
  output: string; nextOffset: number; hasMore: boolean; truncated?: boolean; updatedAt: string;
  createdAt?: string; exitCode?: number | null; signal?: string | null; error: string; cancelRequested?: boolean; activity?: string;
}
export interface ApplicationJobStore { load(): ApplicationJob[]; save(job: ApplicationJob): void; }
export interface ApplicationJobOperations {
  execute(name: string, args: AppToolArgs, sourceId: string, operationId: string): Promise<string>;
  list(): ApplicationJob[];
  verifyProject(hostId: string, directory: string, title: string): Promise<string>;
}
export function terminalApplicationJob(status: ApplicationJobStatus): boolean {
  return status === 'completed' || status === 'failed' || status === 'cancelled' || status === 'interrupted';
}
