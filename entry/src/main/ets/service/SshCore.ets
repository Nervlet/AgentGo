import sshCore from 'libssh_core.so';
import { SshTransport } from './ssh/SshTransport';
import { SshDataTransport } from './ssh/SshDataTransport';
export function nativeSshTransport(): SshTransport { return sshCore; }
export function nativeSshDataTransport(): SshDataTransport { return sshCore; }
