export interface SshSnapshot {
  phase: string;
  message: string;
  fingerprint: string;
  keyType: string;
  output: string;
}
export interface SshTransport {
  create(hostname: string, port: number, directory: string, hostId?: string): number;
  poll(id: number): SshSnapshot;
  trust(id: number, fingerprint: string): boolean;
  authenticate(id: number, username: string, kind: string, secret: string, passphrase: string): boolean;
  write(id: number, data: string): boolean;
  resize(id: number, columns: number, rows: number): boolean;
  close(id: number): boolean;
}
export interface HostTrustStore {
  get(endpoint: string): Promise<string>;
  put(endpoint: string, fingerprint: string): Promise<void>;
}
