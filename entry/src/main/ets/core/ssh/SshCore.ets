import { HiShellLink } from './HiShellLink';
import sshCore from 'libssh_core.so';
import { SshTransport, SshSnapshot } from './SshTransport';
import { SshDataTransport, SshDataSnapshot, SshForwardTransport } from './SshDataTransport';
import { nativeSshMessage } from './NativeSshMessages';

/** Keep localization at the native status boundary, outside terminal and data streams. */
class LocalizedSshTransport implements SshTransport, SshForwardTransport {
  createHiShell(mode: string, target: string, offset: number): Promise<number> {
    return HiShellLink.open(mode, target, offset);
  }
  create(hostname: string, port: number, directory: string): number { return sshCore.create(hostname, port, directory); }
  poll(id: number): SshSnapshot {
    const snapshot = sshCore.poll(id);
    return { phase: snapshot.phase, nativeMessage: snapshot.message, message: nativeSshMessage(snapshot.message),
      fingerprint: snapshot.fingerprint, keyType: snapshot.keyType, output: snapshot.output };
  }
  createExec(hostname: string, port: number, command: string): number { return sshCore.createExec(hostname, port, command); }
  createUpload(hostname: string, port: number, path: string, mode: number, offset: number): number {
    return sshCore.createUpload(hostname, port, path, mode, offset);
  }
  createDownload(hostname: string, port: number, path: string): number { return sshCore.createDownload(hostname, port, path); }
  createTextFile(hostname: string, port: number, directory: string): number { return sshCore.createTextFile(hostname, port, directory); }
  createForward(hostname: string, port: number, direction: string, address: string, listenPort: number, targetHost: string, targetPort: number): number {
    return sshCore.createForward(hostname, port, direction, address, listenPort, targetHost, targetPort);
  }
  pollData(id: number): SshDataSnapshot {
    const snapshot = sshCore.pollData(id);
    return { phase: snapshot.phase, nativeMessage: snapshot.message, message: nativeSshMessage(snapshot.message),
      fingerprint: snapshot.fingerprint, keyType: snapshot.keyType, stdoutBase64: snapshot.stdoutBase64,
      stderrBase64: snapshot.stderrBase64, exitCode: snapshot.exitCode, bytesTransferred: snapshot.bytesTransferred,
      totalBytes: snapshot.totalBytes };
  }
  trust(id: number, fingerprint: string): boolean { return sshCore.trust(id, fingerprint); }
  authenticate(id: number, username: string, kind: string, secret: string, passphrase: string): boolean {
    return sshCore.authenticate(id, username, kind, secret, passphrase);
  }
  write(id: number, data: string): boolean { return sshCore.write(id, data); }
  resize(id: number, columns: number, rows: number): boolean { return sshCore.resize(id, columns, rows); }
  writeBytes(id: number, data: ArrayBuffer): boolean { return sshCore.writeBytes(id, data); }
  finishInput(id: number): boolean { return sshCore.finishInput(id); }
  close(id: number): boolean { return sshCore.close(id); }
}

const transport: LocalizedSshTransport = new LocalizedSshTransport();
export function nativeSshTransport(): SshTransport { return transport; }
export function nativeSshDataTransport(): SshDataTransport { return transport; }
export function nativeSshForwardTransport(): SshForwardTransport { return transport; }
