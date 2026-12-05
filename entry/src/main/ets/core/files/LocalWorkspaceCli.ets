import { cliManager } from '@kit.AbilityKit';

/** Loaded by LocalWorkspaceShell only after its device/version/permission checks. */
export class LocalWorkspaceCli {
  start(command: string, policy: string, timeout: number, event: (kind: string, data: string) => void): Promise<cliManager.CliSessionInfo> {
    return cliManager.execCmd(command, { policy, timeout, yieldMs: 750, callback: {
      onEvent: (message): void => event(message.toolEventType, message.data)
    } });
  }
  clear(id: string): Promise<void> { return cliManager.clearSession(id); }
}
