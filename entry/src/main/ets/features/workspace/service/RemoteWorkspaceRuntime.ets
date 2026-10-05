import { common } from '@kit.AbilityKit';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { SshCommandSession } from '../../../core/ssh/SshCommandSession';
import { SshExecChannel } from '../../../core/ssh/SshExecChannel';
import { nativeSshDataTransport } from '../../../core/ssh/SshCore';
import { KnownHostsStore } from '../../../core/ssh/KnownHostsStore';
import { CredentialRuntime } from '../../../core/credentials/CredentialRuntime';
import { RemoteWorkspaceService } from './RemoteWorkspaceService';
import { RemoteWorkspaceController } from './RemoteWorkspaceController';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { RemoteFileDownload } from './RemoteFileDownload';
import { DeviceDownloadFiles } from './DeviceDownloadFiles';
import { RemoteTextFileService } from './RemoteTextFileService';
import { RemoteEditorPreferences } from './RemoteEditorPreferences';
export interface RemoteWorkspaceHandle { connection: SshCommandSession; controller: RemoteWorkspaceController; download: RemoteFileDownload; editor: RemoteTextFileService; }
export class RemoteWorkspaceRuntime {
  private static connections: Map<string, SshCommandSession> = new Map();
  private static views: Map<string, RemoteWorkspaceHandle> = new Map();
  private static editorPreferences?: RemoteEditorPreferences;
  static hostKey(host: HostProfile): string {
    return [host.id, host.hostname.trim().toLowerCase(), String(host.port), host.username, host.authentication, host.credentialId || '', String(host.removed || false)].join('\0');
  }
  static open(context: common.UIAbilityContext, host: HostProfile, workspaceId: string, directory: string): RemoteWorkspaceHandle {
    if (host.removed) throw new Error('此连接已删除，请在项目中选择有效连接');
    CredentialRuntime.configure(context);
    if (!RemoteWorkspaceRuntime.editorPreferences) RemoteWorkspaceRuntime.editorPreferences = new RemoteEditorPreferences(context);
    const hostKey = RemoteWorkspaceRuntime.hostKey(host), key = hostKey + '\0' + workspaceId + '\0' + directory;
    RemoteWorkspaceRuntime.connections.forEach((value: SshCommandSession, previousKey: string) => {
      if (previousKey.startsWith(host.id + '\0') && previousKey !== hostKey) {
        value.close(); RemoteWorkspaceRuntime.connections.delete(previousKey);
        RemoteWorkspaceRuntime.views.forEach((view: RemoteWorkspaceHandle, viewKey: string) => {
          if (view.connection === value) {
            view.download.dispose(); view.editor.cancel();
            if (view.controller.retainsEditor()) view.controller.invalidateEditor();
            else RemoteWorkspaceRuntime.views.delete(viewKey);
          }
        });
      }
    });
    const cached = RemoteWorkspaceRuntime.views.get(key);
    if (cached) { RemoteWorkspaceRuntime.views.delete(key); RemoteWorkspaceRuntime.views.set(key, cached); return cached; }
    let connection = RemoteWorkspaceRuntime.connections.get(hostKey);
    if (!connection) {
      connection = new SshCommandSession(host, (state: (value: SshConnectionState) => void, data: (value: string) => void): SshExecChannel =>
        new SshExecChannel(nativeSshDataTransport(), new KnownHostsStore(context), CredentialRuntime.connections(), state, data));
      RemoteWorkspaceRuntime.connections.set(hostKey, connection);
    }
    const download = new RemoteFileDownload(host, new DeviceDownloadFiles(context),
      (state: (value: SshConnectionState) => void, bytes: (value: Uint8Array) => Promise<void>): SshExecChannel =>
        new SshExecChannel(nativeSshDataTransport(), new KnownHostsStore(context), CredentialRuntime.connections(), state, (): void => {}, bytes));
    const editor = new RemoteTextFileService(host, directory, (state: (value: SshConnectionState) => void): SshExecChannel =>
      new SshExecChannel(nativeSshDataTransport(), new KnownHostsStore(context), CredentialRuntime.connections(), state));
    const controller = new RemoteWorkspaceController(new RemoteWorkspaceService(connection, directory), editor,
      (): boolean => Array.from(RemoteWorkspaceRuntime.views.values()).filter((view: RemoteWorkspaceHandle) => view.controller.retainsEditor()).length < 8,
      RemoteWorkspaceRuntime.editorPreferences);
    const previousKey = Array.from(RemoteWorkspaceRuntime.views.keys()).find((previous: string) => previous !== key &&
      previous.startsWith(host.id + '\0') && previous.endsWith('\0' + workspaceId + '\0' + directory) && RemoteWorkspaceRuntime.views.get(previous)!.controller.retainsEditor());
    if (previousKey) {
      controller.inheritEditor(RemoteWorkspaceRuntime.views.get(previousKey)!.controller);
      RemoteWorkspaceRuntime.views.delete(previousKey);
    }
    const handle: RemoteWorkspaceHandle = { connection, controller, download, editor };
    RemoteWorkspaceRuntime.views.set(key, handle);
    if (RemoteWorkspaceRuntime.views.size > 8) {
      const oldest = Array.from(RemoteWorkspaceRuntime.views.keys()).find((candidate: string) => candidate !== key && !RemoteWorkspaceRuntime.views.get(candidate)!.controller.retainsEditor());
      if (oldest) { RemoteWorkspaceRuntime.views.get(oldest)?.download.dispose(); RemoteWorkspaceRuntime.views.get(oldest)?.editor.cancel(); RemoteWorkspaceRuntime.views.delete(oldest); }
    }
    // Evicted workspaces must not leave unused sockets polling indefinitely.
    RemoteWorkspaceRuntime.connections.forEach((value: SshCommandSession, connectionKey: string) => {
      if (!Array.from(RemoteWorkspaceRuntime.views.values()).some((view: RemoteWorkspaceHandle) => view.connection === value)) {
        value.close(); RemoteWorkspaceRuntime.connections.delete(connectionKey);
      }
    });
    return handle;
  }
  static back(host: HostProfile, workspaceId: string, directory: string, kind: string): boolean {
    const handle = RemoteWorkspaceRuntime.views.get(RemoteWorkspaceRuntime.hostKey(host) + '\0' + workspaceId + '\0' + directory);
    if (!handle) return false;
    if (handle.editor.state.requiresInteraction) { handle.editor.cancel(); return true; }
    const download = handle.download.snapshot();
    if (download.busy && download.phase === 'receiving' && download.connection.requiresInteraction) {
      handle.download.cancel(); return true;
    }
    return handle.controller.back(kind);
  }
  static refreshHost(hostId: string): void {
    RemoteWorkspaceRuntime.views.forEach((view: RemoteWorkspaceHandle,key: string):void=>{
      if(key.startsWith(hostId+'\0'))view.controller.refreshLoaded();
    });
  }
  static hasFileEdits(hostId: string): boolean {
    return Array.from(RemoteWorkspaceRuntime.views.keys()).some((key: string) => key.startsWith(hostId + '\0') && RemoteWorkspaceRuntime.views.get(key)!.controller.hasFileEdits());
  }
  static detachHost(hostId: string): void {
    RemoteWorkspaceRuntime.connections.forEach((connection: SshCommandSession, key: string) => {
      if (!key.startsWith(hostId + '\0')) return;
      connection.close(); RemoteWorkspaceRuntime.connections.delete(key);
      RemoteWorkspaceRuntime.views.forEach((view: RemoteWorkspaceHandle, viewKey: string) => {
        if (view.connection === connection) {
          view.download.dispose(); view.editor.cancel();
          if (view.controller.hasFileEdits()) view.controller.invalidateEditor();
          else RemoteWorkspaceRuntime.views.delete(viewKey);
        }
      });
    });
  }
  static dispose(): void {
    RemoteWorkspaceRuntime.pause();
    RemoteWorkspaceRuntime.views.forEach((view: RemoteWorkspaceHandle): void => view.download.dispose());
    RemoteWorkspaceRuntime.connections.clear(); RemoteWorkspaceRuntime.views.clear();
  }
  static pause(): void {
    RemoteWorkspaceRuntime.connections.forEach((connection: SshCommandSession) => connection.close());
    RemoteWorkspaceRuntime.views.forEach((view: RemoteWorkspaceHandle): void => { view.download.cancel(); view.editor.cancel(); });
  }
}
