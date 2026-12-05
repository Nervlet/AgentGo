import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { RemoteDirectory, RemoteFile } from '../model/WorkspaceModels';

export interface WorkspaceAuthentication {
  trust?: () => Promise<void>;
  authenticate?: (kind: string, secret: string, passphrase: string) => void;
  selectCredential?: (id: string, kind: string) => void;
  useSaved?: () => Promise<void>;
}
export interface WorkspaceConnection extends WorkspaceAuthentication {
  state: SshConnectionState;
  subscribe(listener: (state: SshConnectionState) => void): () => void;
  close(): void;
}
export interface EditableWorkspaceFile { text: string; revision: string; size: number; }
export interface WorkspaceEditor extends WorkspaceAuthentication {
  state: SshConnectionState;
  read(path: string): Promise<EditableWorkspaceFile>;
  save(path: string, revision: string, text: string): Promise<EditableWorkspaceFile>;
  subscribe(listener: (state: SshConnectionState) => void): () => void;
  cancel(): void;
}
export interface WorkspaceFileSource {
  list(path: string, limit: number): Promise<RemoteDirectory>;
  file(path: string, images?: boolean): Promise<RemoteFile>;
  documentImage?: (path: string, limit: number) => Promise<Uint8Array | undefined>;
}
