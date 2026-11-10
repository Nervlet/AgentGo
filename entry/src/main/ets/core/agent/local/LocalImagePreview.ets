import { localized } from '../../../shared/i18n/Localization';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { AgentDetail } from '../AgentProtocol';

export type LocalImageReader = (offset: number) => Promise<AgentDetail>;

/** Decode at thumbnail size, keeping original pixels in Pi rather than the chat snapshot. */
export async function localImagePreview(detailRef: string, read: LocalImageReader): Promise<AgentDetail> {
  let data = '';
  let offset = 0;
  let mimeType = '';
  while (true) {
    const page = await read(offset);
    if (page.detailRef !== detailRef || page.field !== 'output' || page.nextOffset !== offset + page.text.length ||
      !/^image\/(png|jpeg|gif|webp)$/.test(page.mimeType || '') || (mimeType && page.mimeType !== mimeType) ||
      (page.hasMore && page.nextOffset === offset)) throw new Error(localized($r('app.string.agent_invalid_image_content_response_381')));
    data += page.text; offset = page.nextOffset; mimeType = page.mimeType!;
    if (data.length > 28 * 1024 * 1024) throw new Error(localized($r('app.string.agent_image_is_too_large_436')));
    if (!page.hasMore) break;
  }
  const base64 = new util.Base64Helper();
  const bytes = base64.decodeSync(data);
  const source = image.createImageSource(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
  let packer: image.ImagePacker | undefined;
  try {
    packer = image.createImagePacker();
    const info = await source.getImageInfo();
    if (info.size.width < 1 || info.size.height < 1) throw new Error(localized($r('app.string.agent_invalid_image_dimensions_437')));
    for (const edge of [256, 128, 64]) {
      const scale = Math.min(1, edge / Math.max(info.size.width, info.size.height));
      const pixelMap = await source.createPixelMap({ desiredSize: {
        width: Math.max(1, Math.round(info.size.width * scale)), height: Math.max(1, Math.round(info.size.height * scale))
      } });
      try {
        const packed = await packer.packing(pixelMap, { format: 'image/jpeg', quality: 70 });
        const text = base64.encodeToStringSync(new Uint8Array(packed));
        if (text.length <= 24 * 1024) return { detailRef, field: 'thumbnail', text, mimeType: 'image/jpeg', nextOffset: text.length, hasMore: false };
      } finally { await pixelMap.release(); }
    }
    throw new Error(localized($r('app.string.agent_thumbnail_is_too_large_438')));
  } finally { try { await packer?.release(); } finally { await source.release(); } }
}
