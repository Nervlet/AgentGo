import { localized } from '../../shared/i18n/Localization';
export type LinuxJobStatus = 'preparing' | 'running' | 'completed' | 'failed' | 'cancelled' | 'interrupted';
export interface LinuxJob {
  id: string; operationId: string; sessionId: string; command: string; cwd: string; timeoutSeconds: number;
  status: LinuxJobStatus; createdAt: number; updatedAt: number; message: string; exitCode?: number;
}
export interface LinuxJobOutput { status: LinuxJobStatus; output: string; nextOffset: number; size: number; exitCode?: number; }
export interface LinuxSandboxSnapshot {
  enabled: boolean; revision: number; state: string; message: string; installed: boolean; activeJobs: number;
}
export interface LinuxSandboxDisk { enabled: boolean; revision: number; jobs: LinuxJob[]; }
export interface LinuxSandboxPersistence { load(): LinuxSandboxDisk | undefined; save(value: LinuxSandboxDisk): void; }
export interface LinuxSandboxBackend {
  installed(): boolean;
  running(): boolean;
  prepare(progress: (message: string) => void): Promise<void>;
  start(job: LinuxJob): Promise<void>;
  read(job: LinuxJob, offset: number, limit: number): Promise<LinuxJobOutput>;
  cancel(job: LinuxJob): Promise<void>;
  pause(paused: boolean): Promise<void>;
}
export function linuxJobActive(job: LinuxJob): boolean { return job.status === 'preparing' || job.status === 'running'; }
export function copyLinuxJob(job: LinuxJob): LinuxJob {
  return { id: job.id, operationId: job.operationId, sessionId: job.sessionId, command: job.command, cwd: job.cwd,
    timeoutSeconds: job.timeoutSeconds, status: job.status, createdAt: job.createdAt, updatedAt: job.updatedAt,
    message: job.message, exitCode: job.exitCode };
}
export function linuxQuote(value: string): string {
  if (value.includes('\u0000')) throw new Error(localized($r('app.string.workspace_command_arguments_contain_invalid_characters')));
  return "'" + value.replace(/'/g, "'\"'\"'") + "'";
}
export function linuxDirectory(value: string = '/workspace'): string {
  if (!value.startsWith('/') || value.length > 1024 || /[\r\n\u0000]/.test(value)) throw new Error(localized($r('app.string.workspace_use_an_absolute_directory_inside_linux')));
  return value;
}

/** Trust only the explicit App workspace when host-owned 9p files are used by Git. */
export const LINUX_WORKSPACE_ENV: string = 'export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0=/workspace GIT_CONFIG_KEY_1=safe.directory GIT_CONFIG_VALUE_1="/workspace/*"\n';
