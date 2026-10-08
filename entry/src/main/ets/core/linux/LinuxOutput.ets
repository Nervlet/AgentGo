/** Read up to three extra bytes, then keep a complete UTF-8 character at the page boundary. */
export function linuxOutputPage(bytes: Uint8Array, limit: number, pending: boolean): Uint8Array {
  let end = Math.min(limit, bytes.length);
  while (end < bytes.length && (bytes[end] & 0xc0) === 0x80) end++;
  if (pending && end === bytes.length && end > 0) {
    let start = end - 1;
    while (start > 0 && (bytes[start] & 0xc0) === 0x80) start--;
    const first = bytes[start];
    const width = first >= 0xc2 && first <= 0xdf ? 2 : first >= 0xe0 && first <= 0xef ? 3 : first >= 0xf0 && first <= 0xf4 ? 4 : 1;
    if (end - start < width) end = start;
  }
  return bytes.slice(0, end);
}
