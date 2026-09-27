import sshCore from 'libssh_core.so';
import { SshTransport } from './SshTransport';
import { SshDataTransport } from './SshDataTransport';
import { RoutedSshTransport } from './RoutedSshTransport';
import { CloudflareRuntime } from '../cloudflare/CloudflareRuntime';
const routed = new RoutedSshTransport(sshCore, (hostId: string) => CloudflareRuntime.resolve(hostId));
export function nativeSshTransport(): SshTransport { return routed; }
export function nativeSshDataTransport(): SshDataTransport { return routed; }
export function nativeSshForwardTransport(): RoutedSshTransport { return routed; }
