import { localized } from '../../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { SshCommandSession } from '../../../core/ssh/SshCommandSession';
import { SshExecChannel } from '../../../core/ssh/SshExecChannel';
import { nativeSshDataTransport } from '../../../core/ssh/SshCore';
import { KnownHostsStore } from '../../../core/ssh/KnownHostsStore';
import { CredentialRuntime } from '../../../core/credentials/CredentialRuntime';
import { WorkspaceService } from './WorkspaceService';
import { WorkspaceController, StandardSavePreference } from './WorkspaceController';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { RemoteFileDownload } from './RemoteFileDownload';
import { DeviceDownloadFiles } from './DeviceDownloadFiles';
import { RemoteTextFileService } from './RemoteTextFileService';
import { RemoteEditorPreferences } from './RemoteEditorPreferences';
import { WorkspaceConnection, WorkspaceEditor } from './WorkspaceBackend';
import { LocalWorkspaceFiles } from './LocalWorkspaceFiles';
import { WorkspaceImageCache } from './WorkspaceImageCache';
import { LocalFilesRuntime } from '../../../core/files/LocalFilesRuntime';
export interface WorkspaceHandle { connection: WorkspaceConnection; service: WorkspaceService; controller: WorkspaceController; download?: RemoteFileDownload; editor: WorkspaceEditor; release?: () => void; }
class LocalSavePreference implements StandardSavePreference {
  accepted(): boolean { return true; }
  accept(): void {}
}
export class WorkspaceRuntime {
  private static connections: Map<string, SshCommandSession> = new Map();
  private static views: Map<string, WorkspaceHandle> = new Map();
  private static editorPreferences?: RemoteEditorPreferences;
  static hostKey(host?: HostProfile): string {
    if (!host) return '@local';
    return [host.id, host.hostname.trim().toLowerCase(), String(host.port), host.username, host.authentication, host.credentialId || '', String(host.removed || false)].join('\0');
  }
  static open(context: common.UIAbilityContext, host: HostProfile | undefined, workspaceId: string, directory: string): WorkspaceHandle {
    if (!host) {
      LocalFilesRuntime.configure(context);
      const key = '@local\0' + workspaceId + '\0' + directory;
      const cached = WorkspaceRuntime.views.get(key); if (cached) return cached;
      const files = new LocalWorkspaceFiles(directory);
      const service = new WorkspaceService(undefined, directory, files);
      const preference = new LocalSavePreference();
      const controller = new WorkspaceController(service, files, (): boolean => true, preference);
      const handle: WorkspaceHandle = { connection: files, service, editor: files, controller,
        release: LocalFilesRuntime.store().subscribe((): void => {
          if (controller.view.directoryLoaded || controller.view.directoryLoading) controller.refresh('tree');
        }) };
      WorkspaceRuntime.views.set(key, handle); return handle;
    }
    if (host.removed) throw new Error(localized($r('app.string.workspace_this_connection_was_deleted_select_a_valid_connection')));
    CredentialRuntime.configure(context);
    if (!WorkspaceRuntime.editorPreferences) WorkspaceRuntime.editorPreferences = new RemoteEditorPreferences(context);
    const hostKey = WorkspaceRuntime.hostKey(host);
    const key = hostKey + '\0' + workspaceId + '\0' + directory;
    WorkspaceRuntime.connections.forEach((value: SshCommandSession, previousKey: string) => {
      if (previousKey.startsWith(host.id + '\0') && previousKey !== hostKey) {
        value.close(); WorkspaceRuntime.connections.delete(previousKey);
        WorkspaceRuntime.views.forEach((view: WorkspaceHandle, viewKey: string) => {
          if (view.connection === value) {
            view.download?.dispose(); view.editor.cancel();
            if (view.controller.retainsEditor()) view.controller.invalidateEditor();
            else { view.release?.(); WorkspaceRuntime.views.delete(viewKey); }
          }
        });
      }
    });
    const cached = WorkspaceRuntime.views.get(key);
    if (cached) { WorkspaceRuntime.views.delete(key); WorkspaceRuntime.views.set(key, cached); return cached; }
    let connection = WorkspaceRuntime.connections.get(hostKey);
    if (!connection) {
      connection = new SshCommandSession(host, (state: (value: SshConnectionState) => void, data: (value: string) => void): SshExecChannel =>
        new SshExecChannel(nativeSshDataTransport(), new KnownHostsStore(context), CredentialRuntime.connections(), state, data));
      WorkspaceRuntime.connections.set(hostKey, connection);
    }
    const download = new RemoteFileDownload(host, new DeviceDownloadFiles(context),
      (state: (value: SshConnectionState) => void, bytes: (value: Uint8Array) => Promise<void>): SshExecChannel =>
        new SshExecChannel(nativeSshDataTransport(), new KnownHostsStore(context), CredentialRuntime.connections(), state, (): void => {}, bytes));
    const editor = new RemoteTextFileService(host, directory, (state: (value: SshConnectionState) => void): SshExecChannel =>
      new SshExecChannel(nativeSshDataTransport(), new KnownHostsStore(context), CredentialRuntime.connections(), state));
    const images = new WorkspaceImageCache(context);
    const service = new WorkspaceService(connection, directory, undefined, images);
    const controller = new WorkspaceController(service, editor,
      (): boolean => Array.from(WorkspaceRuntime.views.values()).filter((view: WorkspaceHandle) => view.controller.retainsEditor()).length < 8,
      WorkspaceRuntime.editorPreferences);
    const previousKey = Array.from(WorkspaceRuntime.views.keys()).find((previous: string) => previous !== key &&
      previous.startsWith(host.id + '\0') && previous.endsWith('\0' + workspaceId + '\0' + directory) && WorkspaceRuntime.views.get(previous)!.controller.retainsEditor());
    if (previousKey) {
      controller.inheritEditor(WorkspaceRuntime.views.get(previousKey)!.controller);
      WorkspaceRuntime.views.get(previousKey)?.release?.();
      WorkspaceRuntime.views.delete(previousKey);
    }
    const handle: WorkspaceHandle = { connection, service, controller, download, editor, release: (): void => images.dispose() };
    WorkspaceRuntime.views.set(key, handle);
    if (WorkspaceRuntime.views.size > 8) {
      const oldest = Array.from(WorkspaceRuntime.views.keys()).find((candidate: string) => candidate !== key && !WorkspaceRuntime.views.get(candidate)!.controller.retainsEditor());
      if (oldest) { WorkspaceRuntime.views.get(oldest)?.release?.(); WorkspaceRuntime.views.get(oldest)?.download?.dispose(); WorkspaceRuntime.views.get(oldest)?.editor.cancel(); WorkspaceRuntime.views.delete(oldest); }
    }
    // Evicted workspaces must not leave unused sockets polling indefinitely.
    WorkspaceRuntime.connections.forEach((value: SshCommandSession, connectionKey: string) => {
      if (!Array.from(WorkspaceRuntime.views.values()).some((view: WorkspaceHandle) => view.connection === value)) {
        value.close(); WorkspaceRuntime.connections.delete(connectionKey);
      }
    });
    return handle;
  }
  static back(host: HostProfile | undefined, workspaceId: string, directory: string, kind: string): boolean {
    const handle = WorkspaceRuntime.views.get(WorkspaceRuntime.hostKey(host) + '\0' + workspaceId + '\0' + directory);
    if (!handle) return false;
    if (handle.editor.state.requiresInteraction) { handle.editor.cancel(); return true; }
    const download = handle.download?.snapshot();
    if (download?.busy && download.phase === 'receiving' && download.connection.requiresInteraction) {
      handle.download?.cancel(); return true;
    }
    return handle.controller.back(kind);
  }
  static refreshHost(hostId: string): void {
    WorkspaceRuntime.views.forEach((view: WorkspaceHandle,key: string):void=>{
      if(key.startsWith((hostId || '@local')+'\0'))view.controller.refreshLoaded();
    });
  }
  static hasFileEdits(hostId: string): boolean {
    return Array.from(WorkspaceRuntime.views.keys()).some((key: string) => key.startsWith((hostId || '@local') + '\0') && WorkspaceRuntime.views.get(key)!.controller.hasFileEdits());
  }
  static detachHost(hostId: string): void {
    WorkspaceRuntime.connections.forEach((connection: SshCommandSession, key: string) => {
      if (!key.startsWith((hostId || '@local') + '\0')) return;
      connection.close(); WorkspaceRuntime.connections.delete(key);
      WorkspaceRuntime.views.forEach((view: WorkspaceHandle, viewKey: string) => {
        if (view.connection === connection) {
          view.download?.dispose(); view.editor.cancel();
          if (view.controller.hasFileEdits()) view.controller.invalidateEditor();
          else { view.release?.(); WorkspaceRuntime.views.delete(viewKey); }
        }
      });
    });
  }
  static dispose(): void {
    WorkspaceRuntime.pause();
    WorkspaceRuntime.views.forEach((view: WorkspaceHandle): void => { view.release?.(); view.download?.dispose(); });
    WorkspaceRuntime.connections.clear(); WorkspaceRuntime.views.clear();
  }
  static pause(): void {
    WorkspaceRuntime.connections.forEach((connection: SshCommandSession) => connection.close());
    WorkspaceRuntime.views.forEach((view: WorkspaceHandle): void => { view.download?.cancel(); view.editor.cancel(); });
  }
}
