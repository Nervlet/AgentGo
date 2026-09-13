/** Binary-safe, non-PTY SSH sessions for bootstrap and the Agent bridge.
 * Each id owns a connection and follows connecting -> verify -> auth -> ready.
 * pollData drains both streams; callers must retain decoded bytes across polls.
 */
export interface SshDataSnapshot {
  phase: string;
  message: string;
  fingerprint: string;
  keyType: string;
  stdoutBase64: string;
  stderrBase64: string;
  /** -1 until a clean remote exit (or completed upload) has been observed. */
  exitCode: number;
  /** Number of stdin/upload bytes accepted by the SSH peer. */
  bytesTransferred: number;
}
export interface SshDataTransport {
  /** Executes the supplied command without requesting a PTY. No implicit cd. */
  createExec(hostname: string, port: number, command: string): number;
  /** SFTP creates a new absolute path with EXCL. mode must be 0o600 or 0o700. */
  createUpload(hostname: string, port: number, absoluteRemotePath: string, mode: number): number;
  pollData(id: number): SshDataSnapshot;
  trust(id: number, fingerprint: string): boolean;
  authenticate(id: number, username: string, kind: string, secret: string, passphrase: string): boolean;
  /** Copies 1..65536 bytes. False means not ready, EOF requested, or backpressure. */
  writeBytes(id: number, data: ArrayBuffer): boolean;
  /** Drains queued input then sends EOF. Does not stop reading stdout/stderr. */
  finishInput(id: number): boolean;
  /** Cancels only this connection. Partial upload files are not deleted implicitly. */
  close(id: number): boolean;
}
