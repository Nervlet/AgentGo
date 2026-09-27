import { CloudflareRuntime } from '../cloudflare/CloudflareRuntime';
import { common } from '@kit.AbilityKit';
import { nativeSshTransport } from './SshCore';
import { KnownHostsStore } from './KnownHostsStore';
import { SshSessionManager } from './SshSessionManager';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
export class SshRuntime {
  private static instance?: SshSessionManager;
  static configure(context: common.UIAbilityContext): void {
    CredentialRuntime.configure(context); CloudflareRuntime.configure(context);
    if (!SshRuntime.instance) SshRuntime.instance = new SshSessionManager(nativeSshTransport(), new KnownHostsStore(context), CredentialRuntime.connections());
  }
  static manager(): SshSessionManager {
    if (!SshRuntime.instance) throw new Error('SSH runtime is not initialized');
    return SshRuntime.instance;
  }
}
