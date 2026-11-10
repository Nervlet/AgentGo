import { localized } from '../../../shared/i18n/Localization';
import { util } from '@kit.ArkTS';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { SshExecChannel, DataStateListener } from '../../../core/ssh/SshExecChannel';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';

import { EditableWorkspaceFile, WorkspaceEditor } from './WorkspaceBackend';
export const EDIT_FILE_BYTES: number = 65536;
export type TextFileChannelFactory = (listener: DataStateListener) => SshExecChannel;

/** One independently authenticated SFTP operation. No remote command, interpreter or Agent runtime. */
export class RemoteTextFileService implements WorkspaceEditor {
  private host: HostProfile;
  private directory: string;
  private factory: TextFileChannelFactory;
  private channel?: SshExecChannel;
  private epoch: number = 0;
  private listeners: Set<DataStateListener> = new Set();
  state: SshConnectionState = { phase: 'idle', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0, requiresInteraction: false };
  constructor(host: HostProfile, directory: string, factory: TextFileChannelFactory) {
    this.host = host; this.directory = directory; this.factory = factory;
  }
  subscribe(listener: DataStateListener): () => void { this.listeners.add(listener); listener(this.state); return () => this.listeners.delete(listener); }
  private publish(state: SshConnectionState): void { this.state = state; this.listeners.forEach((listener: DataStateListener) => listener(state)); }
  trust(): Promise<void> { return this.channel?.trust() ?? Promise.resolve(); }
  authenticate(kind: string, secret: string, passphrase: string): void { this.channel?.authenticate(kind, secret, passphrase); }
  selectCredential(id: string, kind: string): void { this.channel?.selectCredential(id, kind); }
  useSaved(): Promise<void> { return this.channel?.useSaved(true) ?? Promise.resolve(); }
  cancel(): void {
    const channel = this.channel; this.channel = undefined; this.epoch++; channel?.close();
    this.publish({ phase: 'closed', message: localized($r('app.string.workspace_file_editing_connection_cancelled')), fingerprint: this.state.fingerprint,
      previousFingerprint: this.state.previousFingerprint, keyType: this.state.keyType, generation: this.epoch, requiresInteraction: false });
  }
  private async request(path: string, revision: string = '', text: string = ''): Promise<EditableWorkspaceFile> {
    if (this.channel) throw new Error(localized($r('app.string.workspace_a_file_editing_operation_is_still_in_progress')));
    // HarmonyOS TextEncoder.encodeInto('') returns undefined instead of an empty array.
    const encoder = new util.TextEncoder(), pathBytes = path.length ? encoder.encodeInto(path) : new Uint8Array(0),
      bytes = text.length ? encoder.encodeInto(text) : new Uint8Array(0);
    if (!path || path.startsWith('/') || path.includes('\0') || pathBytes.length > 4096 ||
      path.split('/').some((part: string) => !part || part === '.' || part === '..')) throw new Error(localized($r('app.string.workspace_invalid_relative_file_path')));
    if (revision && !/^[0-9a-f]{64}$/.test(revision)) throw new Error(localized($r('app.string.workspace_invalid_file_revision_reload_the_file')));
    if (bytes.length > EDIT_FILE_BYTES || text.split('\n').length > 4000) throw new Error(localized($r('app.string.workspace_only_complete_text_up_to_64_kib_4')));
    const epoch = ++this.epoch;
    const channel = this.factory((state: SshConnectionState): void => { if (epoch === this.epoch) this.publish(state); });
    this.channel = channel;
    try {
      await channel.openTextFile(this.host, this.directory);
      await channel.ready;
      if (epoch !== this.epoch) throw new Error(localized($r('app.string.workspace_file_editing_cancelled')));
      // Byte-count framing permits literal newlines, quotes and Unicode in the filename.
      await channel.send(revision + '\n' + String(pathBytes.length) + '\n' + path + text);
      await channel.finishInput();
      const result = await channel.done;
      if (epoch !== this.epoch) throw new Error(localized($r('app.string.workspace_file_editing_cancelled_verify_the_remote_file')));
      if (result.exitCode !== 0) throw new Error(localized($r('app.string.workspace_sftp_operation_not_confirmed_verify_the_remote_file')));
      const split = result.stdout.indexOf('\n');
      const hash = result.stdout.slice(0, split);
      const encoded = result.stdout.slice(split + 1);
      if (split !== 64 || !/^[0-9a-f]{64}$/.test(hash) || encoded.length > 87384 ||
        !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(encoded)) throw new Error(localized($r('app.string.workspace_invalid_sftp_editing_response_verify_the_remote_file')));
      const content = new util.Base64Helper().decodeSync(encoded);
      if (content.length > EDIT_FILE_BYTES) throw new Error(localized($r('app.string.workspace_remote_text_exceeds_64_kib')));
      let value = util.TextDecoder.create('utf-8', { fatal: true, ignoreBOM: true }).decodeToString(content);
      if (value.charCodeAt(0) === 0xFEFF) value = value.slice(1);
      value = value.replace(/\r\n/g, '\n');
      if (value.includes('\r') || /[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/.test(value) || value.split('\n').length > 4000) throw new Error(localized($r('app.string.workspace_the_remote_file_is_not_complete_editable_utf')));
      if (revision && value !== text) throw new Error(localized($r('app.string.workspace_remote_content_differs_from_the_submitted_content_verify')));
      return { text: value, revision: hash, size: content.length };
    } catch (error) {
      if (epoch !== this.epoch) throw new Error(revision ? localized($r('app.string.workspace_sftp_editing_cancelled_the_save_result_is_unconfirmed')) : localized($r('app.string.workspace_sftp_file_read_cancelled')));
      throw error as Error;
    } finally {
      if (this.channel === channel) this.channel = undefined;
      channel.close();
    }
  }
  read(path: string): Promise<EditableWorkspaceFile> { return this.request(path); }
  save(path: string, revision: string, text: string): Promise<EditableWorkspaceFile> {
    if (!revision) return Promise.reject(new Error(localized($r('app.string.workspace_missing_file_revision_reload_the_file'))));
    return this.request(path, revision, text);
  }
}
