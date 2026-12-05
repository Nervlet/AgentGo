import { abilityAccessCtrl, bundleManager } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { localized } from '../../shared/i18n/Localization';
import { desktopWindowChrome } from '../../shared/model/WindowChrome';
import { AppToolArgs, LocalShellExecutor } from '../agent/local/LocalAgentProtocol';
import { LocalFilesRuntime } from './LocalFilesRuntime';

const EXECUTE_CLI = 'ohos.permission.EXEC_PUBLIC_CLI_TOOL';
const OUTPUT_LIMIT = 12000;
const SESSION_NOT_FOUND = 35600032;
interface ShellMount { source: string; mode: string; }
interface ShellPolicy { mounts: ShellMount[]; }
interface ShellResult {
  exitCode: number | null; stdout: string; stderr: string; timedOut: boolean; truncated: boolean;
  status: string; signal: number | null;
}
interface CliError { code?: number; }

function appendOutput(output: string, chunk: string): string {
  // Retain one extra character so truncation is visible even for incremental output.
  return output + chunk.slice(0, OUTPUT_LIMIT + 1 - output.length);
}

/** The system CLI has its own mount view, even though the App owns its workspace. */
export class LocalWorkspaceShell implements LocalShellExecutor {
  available(): boolean {
    try {
      if (!desktopWindowChrome(deviceInfo.deviceType) || !(deviceInfo.distributionOSApiVersion >= 260001) ||
        !canIUse('SystemCapability.Ability.AgentRuntime.Core')) return false;
      const self = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      return abilityAccessCtrl.createAtManager().checkAccessTokenSync(self.appInfo.accessTokenId, EXECUTE_CLI) ===
        abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (_) { return false; }
  }

  async execute(args: AppToolArgs, active: () => boolean): Promise<string> {
    const timeout = args.timeoutSeconds ?? 20;
    const command = args.command;
    if (Object.keys(args).some((key: string): boolean => key !== 'command' && key !== 'timeoutSeconds') ||
      typeof command !== 'string' || !command.trim() || command.length > 8192 || command.includes('\u0000') ||
      !Number.isInteger(timeout) || timeout < 1 || timeout > 60) {
      throw new Error(localized($r('app.string.workspace_local_shell_invalid_request')));
    }
    if (!this.available()) throw new Error(localized($r('app.string.workspace_local_shell_unavailable')));
    if (!active()) throw new Error(localized($r('app.string.workspace_local_shell_stopped')));
    const store = LocalFilesRuntime.store();
    return store.runInWorkspace((directory: string): Promise<string> => this.run(directory, command, timeout, active));
  }

  private async run(directory: string, command: string, timeout: number, active: () => boolean): Promise<string> {
    if (!active()) throw new Error(localized($r('app.string.workspace_local_shell_stopped')));
    // Load only on a supported PC. Importing this native module at startup would break older devices.
    const adapter = await import('./LocalWorkspaceCli');
    const cli = new adapter.LocalWorkspaceCli();
    if (!active()) throw new Error(localized($r('app.string.workspace_local_shell_stopped')));
    const policy: ShellPolicy = { mounts: [{ source: directory, mode: 'rw' }] };
    const quoted = "'" + directory.replace(/'/g, "'\\''") + "'";
    // On MOR-M1 the launcher rejects workDir even after mounting it; cd inside sh succeeds.
    const deadline = Date.now() + timeout * 1000;
    // A yielded session is removed on exit, so polling querySession can lose even a successful result.
    // Collect events from launch. After yielding, this API may omit the exit code on its exit event.
    let stdout = '';
    let stderr = '';
    let ended = false;
    let failed = false;
    const session = await cli.start('cd ' + quoted + ' || exit 125\n' + command, JSON.stringify(policy), timeout + 2,
      (kind: string, data: string): void => {
        if (kind === 'stdout') stdout = appendOutput(stdout, data);
        if (kind === 'stderr' || kind === 'error') stderr = appendOutput(stderr, data);
        if (kind === 'error') failed = true;
        if (kind === 'exit') ended = true;
      });
    try {
      while (session.status === 'running' && !ended) {
        if (!active()) throw new Error(localized($r('app.string.workspace_local_shell_stopped')));
        if (Date.now() >= deadline) throw new Error(localized($r('app.string.workspace_local_shell_timed_out')));
        await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 100); });
      }
      if (!active()) throw new Error(localized($r('app.string.workspace_local_shell_stopped')));
      const result = session.result;
      stdout = result?.outputText ?? stdout;
      stderr = result?.errorText ?? stderr;
      const timedOut = result?.timeOut === true || (session.status === 'running' && Date.now() >= deadline);
      const status = session.status === 'running' ? (failed || timedOut ? 'failed' : 'exited') : session.status;
      const bounded: ShellResult = { status, exitCode: result?.exitCode ?? null, signal: result?.signalNumber ?? null,
        stdout: stdout.slice(0, OUTPUT_LIMIT), stderr: stderr.slice(0, OUTPUT_LIMIT), timedOut,
        truncated: stdout.length > OUTPUT_LIMIT || stderr.length > OUTPUT_LIMIT };
      return JSON.stringify(bounded);
    } finally {
      if (session.status === 'running' && !ended) {
        await cli.clear(session.sessionId).catch((error: CliError): void => {
          if (error.code !== SESSION_NOT_FOUND) {
            throw new Error(localized($r('app.string.workspace_local_shell_stop_unconfirmed')));
          }
        });
      }
    }
  }
}
