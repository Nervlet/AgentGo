import { ConversationListRow } from '../model/ConversationListData';
import { ConversationMessage } from './ConversationMessage';
import { ConversationProcess } from './ConversationProcess';
import { ConversationContentBlock } from './ConversationContentBlock';
import { MarkdownBlockView } from './MarkdownBlockView';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ChatTextSelectionOwner } from '../service/ChatTextSelection';

@Component
export struct ConversationListItem {
  @ObjectLink row: ConversationListRow;
  onBeforeResize: () => void = () => {};
  onToggleProcess: () => void = () => {};
  onContentChanged: () => void = () => {};
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
  aboutToDisappear(): void { this.selections.dispose(); }
  build() {
    Column() {
      if (this.row.kind === 'message') {
        ConversationMessage({ message: this.row.message, onBeforeResize: () => this.onBeforeResize() })
      } else if (this.row.kind === 'header') {
        Row({ space: 6 }) {
          WorkbenchIcon({ name: 'agent', iconSize: 16, color: $r('app.color.text_secondary') })
          Text('助手').fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Blank()
          Text(this.row.message.time).fontSize(11).fontColor($r('app.color.text_muted'))
        }.width('100%').padding({ top: 2 })
      } else if (this.row.kind === 'process') {
        ConversationProcess({ message: this.row.message, detailsInline: false,
          onToggle: () => this.onToggleProcess(), onBeforeResize: () => this.onBeforeResize() })
      } else if (this.row.kind === 'markdown' && this.row.markdown) {
        MarkdownBlockView({ block: this.row.markdown })
      } else if (this.row.kind === 'content' && this.row.content) {
        ConversationContentBlock({ block: this.row.content, detailsInline: false,
          onBeforeResize: () => this.onBeforeResize(), onContentChanged: () => this.onContentChanged() })
      } else if (this.row.text) {
        Text(this.row.text, { controller: this.selections.controller() }).width('100%').fontSize(12).lineHeight(18)
          .fontFamily(this.row.kind === 'toolText' ? 'monospace' : 'HarmonyOS Sans')
          .fontColor(this.row.kind === 'error' ? $r('app.color.error_color') : $r('app.color.text_secondary'))
          .copyOption(CopyOptions.InApp)
          .onTextSelectionChange((start: number, end: number) => this.selections.changed('text', start, end))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
      .padding({ left: this.row.inset ? 14 : 0, right: this.row.inset ? 2 : 0, bottom: 5 })
      .border({ width: { left: this.row.inset ? 1 : 0 }, color: $r('app.color.divider_color') })
  }
}
