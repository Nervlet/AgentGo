import sshCore from 'libssh_core.so';
import { SshTransport } from './ssh/SshTransport';
export function nativeSshTransport(): SshTransport { return sshCore; }
