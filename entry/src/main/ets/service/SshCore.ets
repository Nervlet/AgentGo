import sshCore from 'libssh_core.so';

export interface NativeSshCore {
  backendStatus(): string;
}

export class SshCore {
  static backendStatus(): string {
    return (sshCore as NativeSshCore).backendStatus();
  }
}

