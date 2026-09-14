import { ChatMessageState, ChatContentBlockState } from '../model/MarkdownPresentation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ChatTextSelectionOwner } from '../service/ChatTextSelection';
import { ConversationContentBlock } from './ConversationContentBlock';

@Component
export struct ConversationMessage {
  @ObjectLink message: ChatMessageState;
  onBeforeResize: () => void = (): void => {};
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
  aboutToDisappear(): void { this.selections.dispose(); }
  build() {
    if (this.message.role === 'user') {
      Row() {
        Column({ space: 3 }) {
          Text(this.message.text, { controller: this.selections.controller() }).width('100%').fontSize(14).lineHeight(20)
            .fontColor($r('app.color.text_primary')).copyOption(CopyOptions.InApp)
            .onTextSelectionChange((start: number, end: number) => this.selections.changed('text', start, end))
          if (this.message.time) Text(this.message.time).fontSize(11).fontColor($r('app.color.text_muted'))
        }.width('96%').alignItems(HorizontalAlign.Start).padding({ left: 8, right: 8, top: 6, bottom: 6 })
          .borderRadius(10).backgroundColor($r('app.color.raised_background'))
      }.width('100%').justifyContent(FlexAlign.End)
    } else if (this.message.role === 'system') {
      Text(this.message.text, { controller: this.selections.controller() }).width('100%').fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary'))
        .padding({ top: 3, bottom: 3 }).copyOption(CopyOptions.InApp)
        .onTextSelectionChange((start: number, end: number) => this.selections.changed('text', start, end))
    } else if (this.message.blocks.length > 0 || this.message.error) {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          WorkbenchIcon({ name: 'agent', iconSize: 16, color: $r('app.color.text_secondary') })
          Text('助手').fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Blank()
          Text(this.message.time).fontSize(11).fontColor($r('app.color.text_muted'))
        }.width('100%')
        ForEach(this.message.blocks, (block: ChatContentBlockState) => {
          ConversationContentBlock({ block: block, onBeforeResize: () => this.onBeforeResize() })
        }, (block: ChatContentBlockState) => block.id)
        if (this.message.error) {
          Text(this.message.error).width('100%').fontSize(12).lineHeight(18).fontColor($r('app.color.error_color'))
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 2, bottom: 2 })
    }
  }
}
