import { localized } from '../../shared/i18n/Localization';
import { HostProfile } from '../ssh/HostProfile';
import { AgentImageInput } from '../agent/AgentProtocol';
export interface TaskAttachment {
  id: string;
  name: string;
  size: number;
  status: 'uploading' | 'ready' | 'error';
  transferred: number;
  remotePath: string;
  target: string;
  error: string;
  mimeType?: string;
  localPath?: string;
}

export const MAX_ATTACHMENT_SIZE: number = 50 * 1024 * 1024;
export const MAX_ATTACHMENTS: number = 10;
export const MAX_IMAGE_SIZE: number = 20 * 1024 * 1024;
export const MAX_IMAGE_TOTAL_SIZE: number = 32 * 1024 * 1024;
export function supportedImageMimeType(value: string): boolean {
  return ['image/png', 'image/jpeg', 'image/webp', 'image/gif'].includes(value);
}
/** File signatures, never names/extensions, decide whether an upload enters model vision. */
export function attachmentImageMimeType(bytes: Uint8Array): string {
  if (bytes.length >= 8 && bytes[0] === 137 && bytes[1] === 80 && bytes[2] === 78 && bytes[3] === 71 &&
    bytes[4] === 13 && bytes[5] === 10 && bytes[6] === 26 && bytes[7] === 10) return 'image/png';
  if (bytes.length >= 3 && bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255) return 'image/jpeg';
  if (bytes.length >= 6 && bytes[0] === 71 && bytes[1] === 73 && bytes[2] === 70 && bytes[3] === 56 &&
    (bytes[4] === 55 || bytes[4] === 57) && bytes[5] === 97) return 'image/gif';
  if (bytes.length >= 12 && bytes[0] === 82 && bytes[1] === 73 && bytes[2] === 70 && bytes[3] === 70 &&
    bytes[8] === 87 && bytes[9] === 69 && bytes[10] === 66 && bytes[11] === 80) return 'image/webp';
  return '';
}
export function attachmentImageInputs(files: TaskAttachment[] = [], target: string = ''): AgentImageInput[] {
  if (files.length > MAX_ATTACHMENTS) throw new Error(localized($r('app.string.workspace_up_to_10_files_can_be_attached_to')));
  if (target && files.some((file: TaskAttachment) => file.target !== target)) throw new Error(localized($r('app.string.workspace_the_attachment_host_changed_tap_the_attachment_to')));
  if (files.some((file: TaskAttachment) => file.status !== 'ready')) throw new Error(localized($r('app.string.workspace_wait_for_uploads_to_finish_or_remove_failed')));
  const images = files.filter((file: TaskAttachment) => !!file.mimeType);
  if (images.some((file: TaskAttachment) => !supportedImageMimeType(file.mimeType ?? '') || file.size > MAX_IMAGE_SIZE))
    throw new Error(localized($r('app.string.workspace_image_recognition_supports_png_jpeg_webp_and_gif')));
  if (images.reduce((total: number, file: TaskAttachment) => total + file.size, 0) > MAX_IMAGE_TOTAL_SIZE)
    throw new Error(localized($r('app.string.workspace_images_in_one_message_cannot_exceed_32_mb')));
  return images.map((file: TaskAttachment): AgentImageInput => ({ path: file.remotePath, mimeType: file.mimeType ?? '' }));
}
export const ATTACHMENT_MARKER: string = '\n\nUploaded files (absolute paths on the current machine):\n';
const FILE_ONLY_PROMPT: string = 'Please review the files I attached.';
const IMAGE_ONLY_PROMPT: string = 'Please review the images I attached.';

export function validAttachment(file: TaskAttachment): boolean {
  return !!file && typeof file.id === 'string' && /^[a-f0-9-]{36}$/.test(file.id) &&
    typeof file.name === 'string' && file.name.length > 0 && file.name.length <= 255 &&
    Number.isSafeInteger(file.size) && file.size >= 0 && file.size <= MAX_ATTACHMENT_SIZE &&
    ['uploading', 'ready', 'error'].includes(file.status) &&
    Number.isSafeInteger(file.transferred) && file.transferred >= 0 && file.transferred <= file.size &&
    typeof file.target === 'string' && file.target.length > 0 && typeof file.remotePath === 'string' && !/[\x00-\x1f]/.test(file.remotePath) &&
    (file.status !== 'ready' || file.remotePath.startsWith('/')) && typeof file.error === 'string' &&
    (file.mimeType === undefined || (typeof file.mimeType === 'string' && supportedImageMimeType(file.mimeType) && file.size <= MAX_IMAGE_SIZE)) &&
    (file.localPath === undefined || (typeof file.localPath === 'string' && file.localPath.startsWith('/') &&
      file.localPath.endsWith('/chat-attachments/' + file.id) && !/[\x00-\x1f]/.test(file.localPath)));
}

export function copyAttachment(file: TaskAttachment, restore: boolean = false): TaskAttachment {
  const interrupted = restore && file.status === 'uploading';
  return { id: file.id, name: file.name, size: file.size, transferred: file.transferred,
    target: file.target, status: interrupted ? 'error' : file.status, remotePath: file.remotePath,
    error: interrupted ? localized($r('app.string.workspace_upload_interrupted_tap_to_retry')) : file.error, mimeType: file.mimeType, localPath: file.localPath };
}

function attachmentReference(file: TaskAttachment): string {
  return JSON.stringify({ name: file.name, path: file.remotePath });
}

export const LOCAL_ATTACHMENT_TARGET: string = 'local';

export function attachmentTarget(host: HostProfile, directory: string): string {
  return JSON.stringify([host.id, host.hostname.trim().toLowerCase(), host.port, host.username, directory]);
}

/** Recover already uploaded history images as fresh attachment chips without uploading or duplicating their references. */
export function attachmentsFromHistoryImages(images: AgentImageInput[] | undefined, host: HostProfile | undefined,
  directory: string, newId: () => string): TaskAttachment[] {
  if (!host || !images?.length) return [];
  const target = attachmentTarget(host, directory);
  return images.map((image: AgentImageInput): TaskAttachment => ({ id: newId(),
    name: image.path.slice(image.path.lastIndexOf('/') + 1).slice(0, 255) || localized($r('app.string.workspace_image')), size: 0, transferred: 0,
    remotePath: image.path, mimeType: image.mimeType, target, status: 'ready', error: '' }));
}

export function attachmentPrompt(draft: string, files: TaskAttachment[] = [], target: string = ''): string {
  if (target && files.some((file: TaskAttachment) => file.target !== target)) throw new Error(localized($r('app.string.workspace_the_attachment_host_changed_tap_the_attachment_to')));
  if (files.some((file: TaskAttachment) => file.status !== 'ready')) throw new Error(localized($r('app.string.workspace_wait_for_uploads_to_finish_or_remove_failed')));
  if (!files.length) return draft.trim();
  return (draft.trim() || (files.every((file: TaskAttachment) => !!file.mimeType) ? IMAGE_ONLY_PROMPT : FILE_ONLY_PROMPT)) + ATTACHMENT_MARKER + files.map(attachmentReference).join('\n');
}

interface AttachmentReference { name: string; path: string; }
/** Restore editable text without duplicating image references that are represented by image chips. */
export function attachmentDraftFromPrompt(prompt: string, images?: AgentImageInput[]): string {
  if (!images?.length) return prompt;
  const marker = prompt.lastIndexOf(ATTACHMENT_MARKER);
  if (marker < 0) return prompt;
  const lines = prompt.slice(marker + ATTACHMENT_MARKER.length).split('\n');
  if (!lines.length || lines.length > MAX_ATTACHMENTS) return prompt;
  const retained: string[] = [];
  let removed = false;
  for (const line of lines) {
    let reference: AttachmentReference;
    try { reference = JSON.parse(line) as AttachmentReference; } catch (_) { return prompt; }
    // Only the exact generated footer format may be rewritten. Prose, extra fields and manual edits stay intact.
    if (!reference || typeof reference.name !== 'string' || !reference.name || typeof reference.path !== 'string' ||
      !reference.path.startsWith('/') || JSON.stringify({ name: reference.name, path: reference.path } as AttachmentReference) !== line) return prompt;
    if (images.some((image: AgentImageInput) => image.path === reference.path)) removed = true;
    else retained.push(line);
  }
  if (!removed) return prompt;
  return prompt.slice(0, marker) + (retained.length ? ATTACHMENT_MARKER + retained.join('\n') : '');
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
