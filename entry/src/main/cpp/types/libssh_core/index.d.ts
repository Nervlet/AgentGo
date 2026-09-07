export interface SshSnapshot { phase: string; message: string; fingerprint: string; keyType: string; output: string; }
export interface SshKeyMaterial { privateKey: string; publicKey: string; fingerprint: string; algorithm: string; encrypted: boolean; }
declare const sshCore: {
  generateKey(): Promise<SshKeyMaterial>;
  inspectKey(privateKey: string, passphrase: string): Promise<SshKeyMaterial>;
  create(hostname: string, port: number, directory: string): number;
  poll(id: number): SshSnapshot;
  trust(id: number, fingerprint: string): boolean;
  authenticate(id: number, username: string, kind: string, secret: string, passphrase: string): boolean;
  write(id: number, data: string): boolean;
  resize(id: number, columns: number, rows: number): boolean;
  close(id: number): boolean;
};
export default sshCore;
