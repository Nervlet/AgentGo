import { util } from '@kit.ArkTS';
import { localized } from '../../shared/i18n/Localization';
import { HostProfile } from '../ssh/HostProfile';
import { SshRuntime } from '../ssh/SshRuntime';
import { SshConnectionState } from '../ssh/SshConnectionState';
import { TerminalListener } from '../ssh/SshSessionManager';

export interface TerminalSessions {
  state(id: string): SshConnectionState;
  history(id: string): string[];
  hasSession(id: string): boolean;
  subscribe(id: string, listener: TerminalListener): void;
  unsubscribe(id: string, listener: TerminalListener): void;
  setViewVisible(id: string, visible: boolean): void;
  write(id: string, text: string): boolean;
  resize(id: string, columns: number, rows: number): void;
  disconnect(id: string): void;
  close(id: string): void | Promise<void>;
}

/** SSH terminal access and output decoding shared by native UI and application tools. */
export class TerminalRuntime {
  static manager(): TerminalSessions { return SshRuntime.manager(); }
  static read(id: string): string {
    const chunks = TerminalRuntime.manager().history(id).map((value: string): Uint8Array => new util.Base64Helper().decodeSync(value));
    let size = 0; chunks.forEach((bytes: Uint8Array): void => { size += bytes.length; });
    const bytes = new Uint8Array(size); let offset = 0;
    chunks.forEach((chunk: Uint8Array): void => { bytes.set(chunk, offset); offset += chunk.length; });
    return size ? util.TextDecoder.create('utf-8').decodeToString(bytes) : '';
  }
  static connect(id: string, host: HostProfile | undefined, directory: string): Promise<void> {
    if (!host) return Promise.reject(new Error(localized($r('app.string.workspace_ssh_required'))));
    return SshRuntime.manager().connect(id, host, directory);
  }
  static ensureConnected(id: string, host: HostProfile | undefined, directory: string): Promise<void> {
    if (!host) return Promise.reject(new Error(localized($r('app.string.workspace_ssh_required'))));
    return SshRuntime.manager().ensureConnected(id, host, directory);
  }
}
