import { localized } from '../../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { AttachmentFiles } from './AttachmentFiles';
import { TaskAttachment, copyAttachment, MAX_ATTACHMENTS, MAX_IMAGE_TOTAL_SIZE, LOCAL_ATTACHMENT_TARGET, attachmentTarget } from '../../../core/workspace/TaskAttachment';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { SshCommandSession } from '../../../core/ssh/SshCommandSession';
import { SshConnectionState } from '../../../core/ssh/SshConnectionState';
import { TaskSession, isGlobalTask } from '../../../core/workspace/WorkbenchModels';
import { copyTaskSession } from '../../../core/workspace/WorkbenchManagement';
import { WorkspaceRuntime } from '../../workspace/service/WorkspaceRuntime';
import { LocalFilesRuntime } from '../../../core/files/LocalFilesRuntime';

/** The page state an upload reads and writes; uploads stay bound to their original session. */
export interface AttachmentWorkbench {
  context: () => common.UIAbilityContext;
  tasks: () => TaskSession[];
  hosts: () => HostProfile[];
  updateTask: (task: TaskSession) => void;
  setTasks: (tasks: TaskSession[]) => void;
  toast: (message: string) => void;
  credentialsNeeded: () => void;
}

/** File picking and SFTP uploads for message attachments, with their SSH authentication state. */
@Observed
export class AttachmentUploads {
  picking: boolean = false;
  busy: boolean = false;
  authOpen: boolean = false;
  host: HostProfile = { id: '', name: '', hostname: '', port: 22, username: '', authentication: 'password' };
  state: SshConnectionState = { phase: 'idle', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };
  service?: AttachmentFiles;
  connection?: SshCommandSession;
  private epoch: number = 0;

  files(workbench: AttachmentWorkbench): AttachmentFiles {
    if (!this.service) this.service = new AttachmentFiles(workbench.context());
    return this.service;
  }

  async add(workbench: AttachmentWorkbench, original: TaskSession | undefined, host: HostProfile | undefined, imagesOnly: boolean): Promise<void> {
    if (this.busy || this.picking) return;
    const local = !!original && isGlobalTask(original);
    if (!original || (!local && (!host || host.removed))) return;
    const files = this.files(workbench); const epoch = this.epoch;
    this.picking = true;
    const prepared: TaskAttachment[] = [];
    try {
      const remaining = MAX_ATTACHMENTS - (original.attachments?.length ?? 0);
      const uris = imagesOnly ? await files.selectImages(remaining) : await files.select(remaining);
      const target = local ? LOCAL_ATTACHMENT_TARGET : attachmentTarget(host!, original.directory);
      for (const uri of uris) {
        if (epoch !== this.epoch) break;
        try {
          const file = await files.prepare(uri, target, imagesOnly);
          if (local) {
            // The local agent reads /workspace; keep an absolute workspace copy instead of SFTP.
            file.remotePath = await LocalFilesRuntime.store().importFile(files.cachedPath(file.id), '/workspace/attachments', file.name);
            file.target = target; file.status = 'ready'; file.transferred = file.size; file.error = '';
          }
          const current = workbench.tasks().find((task: TaskSession) => task.id === original.id);
          if (epoch !== this.epoch || !current || current.hostId !== original.hostId || current.directory !== original.directory) {
            await files.remove(file.id); continue;
          }
          if (file.mimeType && (current.attachments ?? []).filter((item: TaskAttachment) => !!item.mimeType)
            .reduce((sum: number, item: TaskAttachment) => sum + item.size, file.size) > MAX_IMAGE_TOTAL_SIZE) {
            await files.remove(file.id); throw new Error(localized($r('app.string.app_images_in_one_message_cannot_exceed_32_mb_in_68')));
          }
          const next = copyTaskSession(current); next.attachments = (next.attachments ?? []).concat([file]);
          workbench.updateTask(next); prepared.push(file);
        } catch (error) { workbench.toast((error as Error).message); }
      }
    } catch (error) { workbench.toast((error as Error).message); }
    finally { this.picking = false; }
    if (prepared.length && epoch === this.epoch && !local) await this.upload(workbench, original, host!, prepared);
  }

  retry(workbench: AttachmentWorkbench, task: TaskSession | undefined, host: HostProfile | undefined, id: string): void {
    if (this.busy || this.picking || !task || !host || host.removed) return;
    const file = task.attachments?.find((item: TaskAttachment) => item.id === id && (item.status === 'error' || item.target !== attachmentTarget(host, task.directory)));
    if (file) this.upload(workbench, task, host, [file]);
  }

  /** Deletes the cached copy once no session or fork draft refers to it. */
  release(workbench: AttachmentWorkbench, id: string): void {
    if (workbench.tasks().some((task: TaskSession) => task.attachments?.some((file: TaskAttachment) => file.id === id) ||
      task.forkDraft?.originalAttachments?.some((file: TaskAttachment) => file.id === id))) return;
    this.files(workbench).remove(id);
  }

  cancel(workbench: AttachmentWorkbench): void {
    this.epoch++; this.connection?.close(); this.authOpen = false;
    const tasks = workbench.tasks();
    if (!tasks.some((task: TaskSession) => task.attachments?.some((file: TaskAttachment) => file.status === 'uploading'))) return;
    workbench.setTasks(tasks.map((task: TaskSession): TaskSession => {
      if (!task.attachments?.some((file: TaskAttachment) => file.status === 'uploading')) return task;
      const next = copyTaskSession(task);
      next.attachments = task.attachments.map((file: TaskAttachment) => copyAttachment(file, true));
      return next;
    }));
  }

  private update(workbench: AttachmentWorkbench, taskId: string, file: TaskAttachment): void {
    const current = workbench.tasks().find((task: TaskSession) => task.id === taskId);
    if (!current?.attachments?.some((item: TaskAttachment) => item.id === file.id)) return;
    const next = copyTaskSession(current);
    next.attachments = current.attachments.map((item: TaskAttachment) => item.id === file.id ? copyAttachment(file) : item);
    workbench.updateTask(next);
  }

  private async upload(workbench: AttachmentWorkbench, original: TaskSession, host: HostProfile, attachments: TaskAttachment[]): Promise<void> {
    const epoch = this.epoch; const files = this.files(workbench);
    const hostKey = WorkspaceRuntime.hostKey(host);
    this.busy = true; this.host = host;
    const connection = files.connection(host); this.connection = connection;
    const detach = connection.subscribe((state: SshConnectionState) => {
      if (this.connection !== connection) return;
      this.state = state; this.authOpen = state.requiresInteraction === true;
      if (this.authOpen) workbench.credentialsNeeded();
    });
    try {
      for (const attachment of attachments) {
        const cancelled = (): boolean => {
          const current = workbench.tasks().find((task: TaskSession) => task.id === original.id);
          const currentHost = workbench.hosts().find((item: HostProfile) => item.id === original.hostId);
          return epoch !== this.epoch || !current || current.directory !== original.directory ||
            !currentHost || WorkspaceRuntime.hostKey(currentHost) !== hostKey ||
            !current.attachments?.some((item: TaskAttachment) => item.id === attachment.id);
        };
        if (cancelled()) {
          this.update(workbench, original.id, copyAttachment(attachment, true)); continue;
        }
        const file = copyAttachment(attachment); file.status = 'uploading'; file.error = ''; file.transferred = 0; file.target = attachmentTarget(host, original.directory);
        this.update(workbench, original.id, file);
        try {
          file.remotePath = await files.upload(connection, file, (bytes: number) => {
            if (!cancelled()) { file.transferred = bytes; this.update(workbench, original.id, file); }
          }, cancelled);
          if (cancelled()) continue;
          file.status = 'ready'; this.update(workbench, original.id, file);
        } catch (error) {
          file.status = 'error'; file.error = (error as Error).message || localized($r('app.string.app_upload_failed_tap_to_retry_72'));
          if (!cancelled()) workbench.toast(file.name + '：' + file.error);
          this.update(workbench, original.id, file);
        }
      }
    } finally {
      detach(); connection.close();
      if (this.connection === connection) {
        this.connection = undefined; this.busy = false; this.authOpen = false;
      }
    }
  }
}
