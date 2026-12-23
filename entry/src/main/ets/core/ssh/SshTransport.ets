export interface SshSnapshot {
  /** Original native-authored message token, retained for locale changes. */
  nativeMessage?: string;
  phase: string;
  message: string;
  fingerprint: string;
  keyType: string;
  output: string;
}
export interface SshTransport {
  createHiShell?(mode: string, target: string, offset: number): Promise<number>;
  create(hostname: string, port: number, directory: string): number;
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
