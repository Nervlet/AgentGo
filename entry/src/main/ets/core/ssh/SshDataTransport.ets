/** Binary-safe, non-PTY SSH sessions for bootstrap and the Agent bridge.
 * Each id owns a connection and follows connecting -> verify -> auth -> ready.
 * pollData drains both streams; callers must retain decoded bytes across polls.
 */
export interface SshDataSnapshot {
  /** Original native-authored message token, retained for locale changes. */
  nativeMessage?: string;
  phase: string;
  message: string;
  fingerprint: string;
  keyType: string;
  stdoutBase64: string;
  stderrBase64: string;
  /** -1 until a clean remote exit (or completed upload) has been observed. */
  exitCode: number;
  /** Bytes uploaded to, or downloaded from, the SSH peer. */
  bytesTransferred: number;
  /** Full SFTP download size; absent or -1 before opening the remote file. */
  totalBytes?: number;
}
export interface SshDataTransport {
  createHiShell?(mode: string, target: string, offset: number): Promise<number>;
  /** Executes the supplied command without requesting a PTY. No implicit cd. */
  createExec(hostname: string, port: number, command: string): number;
  /** Zero offset creates with EXCL. Positive offset resumes a regular file with exact size/mode.
   * The caller must own the private temporary path and verify the final whole-file hash. */
  createUpload(hostname: string, port: number, absoluteRemotePath: string, mode: number, resumeOffset: number): number;
  /** Reads a regular file without text decoding or a shell; unsupported transports fail closed. */
  createDownload?(hostname: string, port: number, absoluteRemotePath: string): number;
  /** Bounded SFTP text-edit request over stdin, no remote shell/interpreter. */
  createTextFile?(hostname: string, port: number, directory: string): number;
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

export interface SshForwardTransport extends SshDataTransport {
  createForward(hostname: string, port: number, direction: string, bindAddress: string, listenPort: number, targetHost: string, targetPort: number): number;
}
