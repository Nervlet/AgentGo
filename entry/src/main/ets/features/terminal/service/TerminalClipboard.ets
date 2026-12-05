import { pasteboard } from '@kit.BasicServicesKit';

export const TERMINAL_COPY_MAX_LENGTH: number = 1024 * 1024;

/** Write only user-selected text, never read the pasteboard or sync it to other devices. */
export async function writeTerminalSelection(text: string): Promise<void> {
  if (typeof text !== 'string' || !text || text.length > TERMINAL_COPY_MAX_LENGTH) throw new Error('Invalid terminal selection');
  const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
  const options = data.getProperty();
  options.shareOption = pasteboard.ShareOption.LOCALDEVICE;
  data.setProperty(options);
  await pasteboard.getSystemPasteboard().setData(data);
}
