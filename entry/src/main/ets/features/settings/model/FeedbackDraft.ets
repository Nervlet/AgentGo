export type FeedbackKind = 'issue' | 'feature' | 'experience' | 'complaint' | 'privacy' | 'security';
export interface FeedbackImage { id: string; name: string; size: number; extension: string; }
export interface FeedbackDraft {
  kind: FeedbackKind;
  message: string;
  contact: string;
  images: FeedbackImage[];
  diagnostics?: string;
  updatedAt: number;
}
export const MAX_FEEDBACK_IMAGES: number = 3;
export const MAX_FEEDBACK_IMAGE_BYTES: number = 5 * 1024 * 1024;
export function emptyFeedbackDraft(): FeedbackDraft {
  return { kind: 'issue', message: '', contact: '', images: [], updatedAt: 0 };
}
export function validFeedbackImage(image: FeedbackImage): boolean {
  return !!image && typeof image.id === 'string' && /^[a-f0-9-]{36}$/.test(image.id) &&
    typeof image.name === 'string' && image.name.length <= 180 &&
    Number.isInteger(image.size) && image.size > 0 && image.size <= MAX_FEEDBACK_IMAGE_BYTES &&
    (image.extension === 'png' || image.extension === 'jpg' || image.extension === 'webp');
}
export function validFeedbackDraft(value: FeedbackDraft): boolean {
  return !!value && (value.kind === 'issue' || value.kind === 'feature' || value.kind === 'experience' ||
    value.kind === 'complaint' || value.kind === 'privacy' || value.kind === 'security') &&
    typeof value.message === 'string' && value.message.length <= 2000 && typeof value.contact === 'string' && value.contact.length <= 120 &&
    (value.diagnostics === undefined || (typeof value.diagnostics === 'string' && value.diagnostics.length <= 6000)) &&
    Number.isFinite(value.updatedAt) && value.updatedAt >= 0 && Array.isArray(value.images) && value.images.length <= MAX_FEEDBACK_IMAGES &&
    value.images.every((image: FeedbackImage) => validFeedbackImage(image)) &&
    new Set(value.images.map((image: FeedbackImage) => image.id)).size === value.images.length;
}
export function feedbackImageExtension(bytes: Uint8Array): string {
  if (bytes.length >= 8 && bytes[0] === 137 && bytes[1] === 80 && bytes[2] === 78 && bytes[3] === 71 &&
    bytes[4] === 13 && bytes[5] === 10 && bytes[6] === 26 && bytes[7] === 10) return 'png';
  if (bytes.length >= 3 && bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255) return 'jpg';
  if (bytes.length >= 12 && bytes[0] === 82 && bytes[1] === 73 && bytes[2] === 70 && bytes[3] === 70 &&
    bytes[8] === 87 && bytes[9] === 69 && bytes[10] === 66 && bytes[11] === 80) return 'webp';
  return '';
}
