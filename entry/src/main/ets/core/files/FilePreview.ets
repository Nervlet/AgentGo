export const IMAGE_PREVIEW_BYTES: number = 16 * 1024 * 1024;
export const IMAGE_PREVIEW_CHUNK: number = 384 * 1024;

export function imagePreviewMime(path: string): string {
  const extension = path.slice(path.lastIndexOf('/') + 1).split('.').pop()?.toLowerCase() ?? '';
  if (extension === 'jpg' || extension === 'jpeg') return 'image/jpeg';
  if (extension === 'png') return 'image/png';
  if (extension === 'gif') return 'image/gif';
  if (extension === 'webp') return 'image/webp';
  if (extension === 'bmp') return 'image/bmp';
  if (extension === 'svg') return 'image/svg+xml';
  if (extension === 'heic' || extension === 'heif') return 'image/heic';
  return '';
}

export function markdownPreview(path: string): boolean {
  return /\.(md|markdown|mdown|mkd)$/i.test(path);
}
