import { TaskAttachment } from '../../../core/workspace/TaskAttachment';

@Observed
export class ComposerAttachmentState implements TaskAttachment {
  id: string;
  name: string = '';
  size: number = 0;
  status: 'uploading' | 'ready' | 'error' = 'uploading';
  transferred: number = 0;
  remotePath: string = '';
  target: string = '';
  error: string = '';
  mimeType?: string;
  localPath?: string;
  constructor(file: TaskAttachment) { this.id = file.id; this.update(file); }
  update(file: TaskAttachment): void {
    this.name = file.name; this.size = file.size; this.status = file.status; this.transferred = file.transferred;
    this.remotePath = file.remotePath; this.target = file.target; this.error = file.error;
    this.mimeType = file.mimeType; this.localPath = file.localPath;
  }
}

/** Upload ticks update the existing tile, so an open preview is not destroyed. */
export function updateComposerAttachments(previous: ComposerAttachmentState[], files: TaskAttachment[]): ComposerAttachmentState[] {
  return files.map((file: TaskAttachment): ComposerAttachmentState => {
    const retained = previous.find((item: ComposerAttachmentState) => item.id === file.id);
    if (retained) { retained.update(file); return retained; }
    return new ComposerAttachmentState(file);
  });
}
