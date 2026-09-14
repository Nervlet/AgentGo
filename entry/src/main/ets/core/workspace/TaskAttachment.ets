import { HostProfile } from '../ssh/HostProfile';
export interface TaskAttachment {
  id: string;
  name: string;
  size: number;
  status: 'uploading' | 'ready' | 'error';
  transferred: number;
  remotePath: string;
  target: string;
  error: string;
}

export const MAX_ATTACHMENT_SIZE: number = 50 * 1024 * 1024;
export const MAX_ATTACHMENTS: number = 10;
const ATTACHMENT_MARKER: string = '\n\n已上传文件（当前机器上的绝对路径）：\n';
const FILE_ONLY_PROMPT: string = '请查看我添加的文件。';

export function validAttachment(file: TaskAttachment): boolean {
  return !!file && typeof file.id === 'string' && /^[a-f0-9-]{36}$/.test(file.id) &&
    typeof file.name === 'string' && file.name.length > 0 && file.name.length <= 255 &&
    Number.isSafeInteger(file.size) && file.size >= 0 && file.size <= MAX_ATTACHMENT_SIZE &&
    ['uploading', 'ready', 'error'].includes(file.status) &&
    Number.isSafeInteger(file.transferred) && file.transferred >= 0 && file.transferred <= file.size &&
    typeof file.target === 'string' && file.target.length > 0 && typeof file.remotePath === 'string' && !/[\x00-\x1f]/.test(file.remotePath) &&
    (file.status !== 'ready' || file.remotePath.startsWith('/')) && typeof file.error === 'string';
}

export function copyAttachment(file: TaskAttachment, restore: boolean = false): TaskAttachment {
  const interrupted = restore && file.status === 'uploading';
  return { id: file.id, name: file.name, size: file.size, transferred: file.transferred,
    target: file.target, status: interrupted ? 'error' : file.status, remotePath: file.remotePath,
    error: interrupted ? '上传已中断，点击重试' : file.error };
}

function attachmentReference(file: TaskAttachment): string {
  return JSON.stringify({ name: file.name, path: file.remotePath });
}

export function attachmentTarget(host: HostProfile, directory: string): string {
  return JSON.stringify([host.id, host.hostname.trim().toLowerCase(), host.port, host.username, directory]);
}

export function attachmentPrompt(draft: string, files: TaskAttachment[] = [], target: string = ''): string {
  if (target && files.some((file: TaskAttachment) => file.target !== target)) throw new Error('附件所属机器已变更，请点击附件重新上传');
  if (files.some((file: TaskAttachment) => file.status !== 'ready')) throw new Error('请等待文件上传完成，或移除上传失败的文件');
  if (!files.length) return draft.trim();
  return (draft.trim() || FILE_ONLY_PROMPT) + ATTACHMENT_MARKER + files.map(attachmentReference).join('\n');
}

export interface AcceptedAttachmentDraft { draft: string; attachments: TaskAttachment[]; }
export function acceptAttachmentPrompt(draft: string, files: TaskAttachment[], accepted: string): AcceptedAttachmentDraft {
  if (!accepted) return { draft, attachments: files };
  const marker = accepted.lastIndexOf(ATTACHMENT_MARKER);
  const text = marker < 0 ? accepted : accepted.slice(0, marker);
  const references = marker < 0 ? [] : accepted.slice(marker + ATTACHMENT_MARKER.length).split('\n');
  return { draft: draft.trim() === text ? '' : draft,
    attachments: files.filter((file: TaskAttachment) => file.status !== 'ready' || !references.includes(attachmentReference(file))) };
}

export function attachmentSize(size: number): string {
  if (size < 1024) return size + ' B';
  if (size < 1024 * 1024) return Math.ceil(size / 1024) + ' KB';
  return (size / (1024 * 1024)).toFixed(1) + ' MB';
}
