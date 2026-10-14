import { localized } from '../../../shared/i18n/Localization';
import { AgentDetail } from '../../../core/agent/AgentProtocol';

export type ConversationImageReader = (ref: string, field: string, offset: number) => Promise<AgentDetail>;

/** Image bytes are disposable view state, never part of the saved chat or list model. */
export async function readConversationImage(read: ConversationImageReader, ref: string, thumbnail: boolean,
  current: () => boolean): Promise<string> {
  const field = thumbnail ? 'thumbnail' : 'output';
  let offset = 0;
  let data = '';
  let mimeType = '';
  while (current()) {
    const page = await read(ref, field, offset);
    if (!current()) return '';
    if (page.detailRef !== ref || page.field !== field || !/^image\/(png|jpeg|gif|webp)$/.test(page.mimeType ?? '') ||
      (mimeType && page.mimeType !== mimeType) || page.nextOffset !== offset + page.text.length ||
      (page.hasMore && page.nextOffset <= offset) || data.length + page.text.length > (thumbnail ? 32768 : 28 * 1024 * 1024))
      throw new Error(localized($r('app.string.chat_invalid_image_response_try_again')));
    mimeType = page.mimeType!; data += page.text; offset = page.nextOffset;
    if (!page.hasMore) {
      if (!data) throw new Error(localized($r('app.string.chat_image_content_is_empty')));
      return 'data:' + mimeType + ';base64,' + data;
    }
  }
  return '';
}
