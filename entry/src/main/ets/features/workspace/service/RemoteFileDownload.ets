import { HostProfile } from '../../../core/ssh/HostProfile';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { SshExecResult } from '../../../core/ssh/SshExecChannel';

export interface DownloadFile {
  write(bytes: Uint8Array): Promise<void>;
  finish(): Promise<number>;
  save(name: string, cancelled: () => boolean, copying: () => void): Promise<boolean>;
  dispose(): Promise<void>;
}
export interface DownloadFiles { create(): Promise<DownloadFile>; }
export interface DownloadChannel {
  totalBytes: number;
  done: Promise<SshExecResult>;
  openDownload(host: HostProfile, path: string): Promise<void>;
  drainOutput(): Promise<void>;
  close(): void;
  trust(): Promise<void>;
  authenticate(kind: string, secret: string, passphrase: string): void;
  selectCredential(id: string, kind: string): void;
  useSaved(unlock?: boolean): Promise<void>;
}
export type DownloadFactory = (state: (value: SshConnectionState) => void, bytes: (value: Uint8Array) => Promise<void>) => DownloadChannel;
export interface DownloadView {
  phase: string; name: string; message: string; transferred: number; total: number; busy: boolean; connection: SshConnectionState;
}
export function emptyDownloadView(): DownloadView {
  return { phase: 'idle', name: '', message: '', transferred: 0, total: -1, busy: false,
    connection: { phase: 'idle', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 } };
}
export function downloadPath(root: string, relative: string): string {
  if (!root.startsWith('/') || root.includes('\0') || !relative || relative.startsWith('/') || relative.includes('\0') ||
    relative.split('/').some((part: string): boolean => part === '..')) throw new Error('下载路径无效，请刷新目录后重试');
  return (root === '/' ? '' : root.replace(/\/$/, '')) + '/' + relative;
}
export function downloadName(path: string): string {
  return (path.split('/').pop() ?? '').replace(/[\x00-\x1f\x7f\\/:*?"<>|]/g, '_').slice(0, 80).replace(/[\ud800-\udbff]$/, '') || 'download';
}
export function downloadSize(value: number): string {
  if (value < 0) return '未知大小';
  if (value < 1024) return value + ' B';
  if (value < 1024 * 1024) return (value / 1024).toFixed(1) + ' KiB';
  if (value < 1024 * 1024 * 1024) return (value / (1024 * 1024)).toFixed(1) + ' MiB';
  return (value / (1024 * 1024 * 1024)).toFixed(2) + ' GiB';
}
/** One bounded, binary-safe download per workspace. The view never owns its lifetime. */
export class RemoteFileDownload {
  private value: DownloadView = emptyDownloadView();
  private listeners: Set<(view: DownloadView) => void> = new Set();
  private channel?: DownloadChannel;
  private cancelled: boolean = false;
  private disposed: boolean = false;
  private host: HostProfile;
  private files: DownloadFiles;
  private factory: DownloadFactory;
  constructor(host: HostProfile, files: DownloadFiles, factory: DownloadFactory) { this.host = host; this.files = files; this.factory = factory; }
  snapshot(): DownloadView {
    const v = this.value, c = v.connection;
    return { phase: v.phase, name: v.name, message: v.message, transferred: v.transferred, total: v.total, busy: v.busy,
      connection: { phase: c.phase, message: c.message, fingerprint: c.fingerprint, previousFingerprint: c.previousFingerprint, keyType: c.keyType,
        generation: c.generation, requiresInteraction: c.requiresInteraction, credentialId: c.credentialId, credentialKind: c.credentialKind,
        credentialBusy: c.credentialBusy, hostId: c.hostId } };
  }
  subscribe(listener: (view: DownloadView) => void): () => void {
    this.listeners.add(listener); listener(this.snapshot()); return (): void => { this.listeners.delete(listener); };
  }
  private publish(): void {
    if (!this.disposed) this.listeners.forEach((listener: (view: DownloadView) => void): void => {
      try { listener(this.snapshot()); } catch (_) { /* A detached view must not abort a file transfer. */ }
    });
  }
  private check(): void { if (this.cancelled || this.disposed) throw new Error('下载已取消'); }
  async start(root: string, relative: string): Promise<void> {
    if (this.value.busy || this.disposed) return;
    this.cancelled = false; this.value = emptyDownloadView(); this.value.busy = true;
    this.value.phase = 'receiving'; this.value.name = relative; this.value.message = '正在准备下载'; this.publish();
    let file: DownloadFile | undefined; let channel: DownloadChannel | undefined;
    try {
      const path = downloadPath(root, relative);
      if (this.host.removed) throw new Error('SSH 连接已移除');
      file = await this.files.create(); this.check();
      const destination = file;
      channel = this.factory((state: SshConnectionState): void => {
        if (this.cancelled || this.disposed) return;
        this.value.connection = state;
        if (this.channel && this.channel.totalBytes >= 0) this.value.total = this.channel.totalBytes;
        this.value.message = state.phase === 'ready' ? '正在接收完整文件' : state.phase === 'closed' ? '正在校验接收结果' : state.message;
        this.publish();
      }, async (bytes: Uint8Array): Promise<void> => {
        this.check(); await destination.write(bytes); this.check();
        this.value.transferred += bytes.length; this.value.total = this.channel?.totalBytes ?? -1; this.publish();
      });
      this.channel = channel;
      await channel.openDownload(this.host, path);
      const result = await channel.done; await channel.drainOutput(); this.check();
      if (result.exitCode !== 0) throw new Error('文件下载未正常完成，请重试');
      const size = await file.finish(); this.check(); this.value.total = channel.totalBytes;
      if (channel.totalBytes < 0 || size !== channel.totalBytes || this.value.transferred !== channel.totalBytes)
        throw new Error('接收文件不完整，未保存到目标位置');
      this.value.phase = 'choosing'; this.value.message = '接收完成，请选择保存位置'; this.publish();
      const saved = await file.save(downloadName(relative), (): boolean => this.cancelled || this.disposed, (): void => {
        this.value.phase = 'saving'; this.value.message = '正在保存到所选位置'; this.publish();
      });
      this.value.phase = saved ? 'complete' : 'cancelled'; this.value.message = saved ? '已保存到所选位置' : '已取消保存';
    } catch (error) {
      this.value.phase = this.cancelled || this.disposed ? 'cancelled' : 'error';
      this.value.message = this.cancelled || this.disposed ? '下载已取消，临时文件已清理' : (error as Error).message || '下载失败，请重试';
    } finally {
      this.channel = undefined; channel?.close(); await channel?.drainOutput();
      try { await file?.dispose(); }
      catch (_) { this.value.message += '；临时文件清理失败，请清理 App 缓存'; }
      this.value.busy = false; this.publish();
    }
  }
  cancel(): void {
    if (!this.value.busy || this.value.phase !== 'receiving') return;
    this.cancelled = true; this.value.message = '正在取消下载'; this.publish(); this.channel?.close();
  }
  clear(): void { if (!this.value.busy) { this.value = emptyDownloadView(); this.publish(); } }
  dispose(): void { this.disposed = true; this.cancelled = true; this.channel?.close(); this.listeners.clear(); }
  trust(): Promise<void> { return this.channel?.trust() ?? Promise.resolve(); }
  authenticate(kind: string, secret: string, passphrase: string): void { this.channel?.authenticate(kind, secret, passphrase); }
  selectCredential(id: string, kind: string): void { this.channel?.selectCredential(id, kind); }
  useSaved(): Promise<void> { return this.channel?.useSaved(true) ?? Promise.resolve(); }
}
