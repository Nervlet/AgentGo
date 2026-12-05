import { deviceInfo, pasteboard } from '@kit.BasicServicesKit';

export function writeLocalPlainText(text: string): void {
  const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
  const property = data.getProperty();
  property.shareOption = pasteboard.ShareOption.LOCALDEVICE;
  data.setProperty(property);
  pasteboard.getSystemPasteboard().setDataSync(data);
}

/** Return false after a direct write so the native rich-text copy cannot overwrite it. */
export function copySelectionAsPlainText(text: string): boolean {
  if (!text) return true;
  try {
    writeLocalPlainText(text);
    return false;
  } catch (_) { return true; } // Fall back to normal system copying if the direct write fails.
}

class LocalSelectionCopyModifier implements AttributeModifier<TextAttribute> {
  private grouped: boolean;
  constructor(grouped: boolean) { this.grouped = grouped; }

  applyNormalAttribute(attributes: TextAttribute): void {
    // ArkUI routes Ctrl+C to the selected Text only when that Text can take focus.
    attributes.textSelectable(TextSelectableMode.SELECTABLE_FOCUSABLE);
    if (!this.grouped && deviceInfo.sdkApiVersion >= 26) attributes.onWillCopy(copySelectionAsPlainText);
  }
}

/** Never attach to password, key or token views. */
export const localSelectionCopy = new LocalSelectionCopyModifier(false);
/** In a SelectionContainer only the container writes to the clipboard, once for the entire selection. */
export const groupedSelectionCopy = new LocalSelectionCopyModifier(true);
