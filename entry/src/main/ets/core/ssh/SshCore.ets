import sshCore from 'libssh_core.so';
import { SshTransport } from './SshTransport';
import { SshDataTransport, SshForwardTransport } from './SshDataTransport';

export function nativeSshTransport(): SshTransport { return sshCore; }
export function nativeSshDataTransport(): SshDataTransport { return sshCore; }
export function nativeSshForwardTransport(): SshForwardTransport { return sshCore; }
