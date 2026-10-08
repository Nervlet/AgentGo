import { util } from '@kit.ArkTS';
import { HostProfile } from '../ssh/HostProfile';
import { SshRuntime } from '../ssh/SshRuntime';
import { SshConnectionState } from '../ssh/SshConnectionState';
import { TerminalListener } from '../ssh/SshSessionManager';
import { LinuxTerminalManager } from '../linux/LinuxTerminalManager';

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

/** A missing SSH host explicitly selects the device's Linux environment. */
export class TerminalRuntime {
  private static local: LinuxTerminalManager = new LinuxTerminalManager();
  static manager(host?: HostProfile): TerminalSessions { return host ? SshRuntime.manager() : TerminalRuntime.local; }
  static read(id: string, host?: HostProfile): string {
    const chunks = TerminalRuntime.manager(host).history(id).map((value: string): Uint8Array => new util.Base64Helper().decodeSync(value));
    let size = 0; chunks.forEach((bytes: Uint8Array): void => { size += bytes.length; });
    const bytes = new Uint8Array(size); let offset = 0;
    chunks.forEach((chunk: Uint8Array): void => { bytes.set(chunk, offset); offset += chunk.length; });
    return size ? util.TextDecoder.create('utf-8').decodeToString(bytes) : '';
  }
  static connect(id: string, host: HostProfile | undefined, directory: string): Promise<void> {
    return host ? SshRuntime.manager().connect(id, host, directory) : TerminalRuntime.local.connect(id, directory);
  }
  static ensureConnected(id: string, host: HostProfile | undefined, directory: string): Promise<void> {
    return host ? SshRuntime.manager().ensureConnected(id, host, directory) : TerminalRuntime.local.ensureConnected(id, directory);
  }
}
