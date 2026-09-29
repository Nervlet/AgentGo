export interface SshSnapshot { phase: string; message: string; fingerprint: string; keyType: string; output: string; }
export interface SshDataSnapshot { phase: string; message: string; fingerprint: string; keyType: string; stdoutBase64: string; stderrBase64: string; exitCode: number; bytesTransferred: number; totalBytes?: number; }
export interface SshKeyMaterial { privateKey: string; publicKey: string; fingerprint: string; algorithm: string; encrypted: boolean; }
declare const sshCore: {
  createForward(hostname: string, port: number, direction: string, bindAddress: string, listenPort: number, targetHost: string, targetPort: number,
    tunnelHostname?: string, clientId?: string, clientSecret?: string, caDirectory?: string): number;
  createTunnel(hostname: string, port: number, target: string, mode: number, permissions: number, resumeOffset: number,
    tunnelHostname: string, clientId: string, clientSecret: string, caDirectory: string): number;
  generateKey(): Promise<SshKeyMaterial>;
  inspectKey(privateKey: string, passphrase: string): Promise<SshKeyMaterial>;
  createExec(hostname: string, port: number, command: string): number;
  createUpload(hostname: string, port: number, absoluteRemotePath: string, mode: number, resumeOffset?: number): number;
  createDownload(hostname: string, port: number, absoluteRemotePath: string): number;
  createTextFile(hostname: string, port: number, directory: string): number;
  pollData(id: number): SshDataSnapshot;
  writeBytes(id: number, data: ArrayBuffer): boolean;
  finishInput(id: number): boolean;
  create(hostname: string, port: number, directory: string): number;
  poll(id: number): SshSnapshot;
  trust(id: number, fingerprint: string): boolean;
  authenticate(id: number, username: string, kind: string, secret: string, passphrase: string): boolean;
  write(id: number, data: string): boolean;
  resize(id: number, columns: number, rows: number): boolean;
  close(id: number): boolean;
};
export default sshCore;
