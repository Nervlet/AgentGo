export const IMAGE_PREVIEW_BYTES: number = 16 * 1024 * 1024;
// The SSH command channel base64-encodes its output; an inline image must fit
// inside its 2 MiB reply budget even when the command itself also uses base64.
export const DOCUMENT_IMAGE_LIMIT: number = 1024 * 1024;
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

function startsWithBytes(bytes: Uint8Array, signature: number[], offset: number = 0): boolean {
  return signature.every((value: number, index: number) => bytes[index + offset] === value);
}

/** Only passive raster formats with matching file signatures enter ArkWeb. */
export function documentImageMime(path: string, bytes: Uint8Array): string {
  const mime = imagePreviewMime(path);
  if (mime === 'image/png' && startsWithBytes(bytes, [137, 80, 78, 71, 13, 10, 26, 10])) return mime;
  if (mime === 'image/jpeg' && startsWithBytes(bytes, [255, 216, 255])) return mime;
  if (mime === 'image/gif' && startsWithBytes(bytes, [71, 73, 70, 56]) && (bytes[4] === 55 || bytes[4] === 57) && bytes[5] === 97) return mime;
  if (mime === 'image/webp' && startsWithBytes(bytes, [82, 73, 70, 70]) && startsWithBytes(bytes, [87, 69, 66, 80], 8)) return mime;
  if (mime === 'image/bmp' && startsWithBytes(bytes, [66, 77])) return mime;
  return '';
}

export function markdownPreview(path: string): boolean {
  return /\.(md|markdown|mdown|mkd)$/i.test(path);
}
