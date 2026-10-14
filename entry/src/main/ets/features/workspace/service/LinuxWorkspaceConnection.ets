import { localized } from '../../../shared/i18n/Localization';
import { util } from '@kit.ArkTS';
import { LinuxSandboxRuntime } from '../../../core/linux/LinuxSandboxRuntime';
import { linuxQuote, LINUX_WORKSPACE_ENV } from '../../../core/linux/LinuxSandboxModels';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { SshExecResult } from '../../../core/ssh/SshExecChannel';
import { WorkspaceConnection } from './WorkspaceBackend';

/** Short workspace reads use the control channel; interactive input uses its own TTY sockets. */
export class LinuxWorkspaceConnection implements WorkspaceConnection {
  state: SshConnectionState = { phase: 'ready', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  private tail: Promise<void> = Promise.resolve();
  run(command: string): Promise<SshExecResult> {
    const result = this.tail.then(async (): Promise<SshExecResult> => {
      const lease = 'workspace-' + util.generateRandomUUID(false);
      LinuxSandboxRuntime.retain(lease, true);
      try {
        await LinuxSandboxRuntime.service().prepare();
        const result = await LinuxSandboxRuntime.vm().shell('timeout 30 /bin/sh -c ' + linuxQuote(
          // Git may be installed later. Report that explicitly rather than showing an ordinary non-repository state.
          'command -v git >/dev/null || { printf %s ' + linuxQuote(localized($r('app.string.workspace_run_apk_add_git_in_the_terminal_then'))) + '; exit 127; }\n' +
          LINUX_WORKSPACE_ENV + command) + ' 2>&1');
        const output = util.TextDecoder.create('utf-8').decodeToString(result.bytes);
        return { stdout: output, stderr: result.exitCode ? output : '', exitCode: result.exitCode };
      } finally { LinuxSandboxRuntime.retain(lease, false); }
    });
    this.tail = result.then((): void => {}, (): void => {}); return result;
  }
  subscribe(listener: (state: SshConnectionState) => void): () => void { listener(this.state); return (): void => {}; }
  close(): void {}
}
