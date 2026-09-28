import { pasteboard } from '@kit.BasicServicesKit';
import { ChatMessageState, ChatContentBlockState, assistantReplyText } from '../model/MarkdownPresentation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ChatTextSelectionOwner } from '../service/ChatTextSelection';
import { ConversationContentBlock } from './ConversationContentBlock';
import { ConversationReplyActions } from './ConversationReplyActions';

@Component
export struct ConversationMessage {
  @ObjectLink message: ChatMessageState;
  @Prop forkEnabled: boolean = false;
  @State private copied: boolean = false;
  onFork: () => void = () => {};
  onBeforeResize: () => void = (): void => {};
  private copiedTimer: number = -1;
  private alive: boolean = true;
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
  aboutToAppear(): void { this.alive = true; }
  aboutToDisappear(): void {
    this.alive = false; this.copied = false;
    this.selections.dispose();
    if (this.copiedTimer !== -1) clearTimeout(this.copiedTimer);
  }
  private async copyMessage(): Promise<void> {
    const id = this.message.id;
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.message.text));
      if (!this.alive || this.message.id !== id) return;
      this.copied = true;
      if (this.copiedTimer !== -1) clearTimeout(this.copiedTimer);
      this.copiedTimer = setTimeout((): void => { this.copied = false; this.copiedTimer = -1; }, 1800);
    } catch (_) {
      if (!this.alive) return;
      try { this.getUIContext().getPromptAction().showToast({ message: '复制失败，请重试', duration: 2000 }); } catch (_) {}
    }
  }
  build() {
    if (this.message.role === 'user') {
      Row() {
        Column({ space: 2 }) {
          Text(this.message.text, { controller: this.selections.controller() }).width('100%').fontSize(14).lineHeight(20)
            .fontColor($r('app.color.text_primary')).copyOption(CopyOptions.InApp)
            .onTextSelectionChange((start: number, end: number) => this.selections.changed('text', start, end))
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .borderRadius(12).backgroundColor($r('app.color.subtle_background'))
          Row({ space: 2 }) {
            if (this.message.time) {
              Text(this.message.time).fontSize(11).fontColor($r('app.color.text_muted')).margin({ right: 6 })
            }
            Blank()
            Button({ type: ButtonType.Normal, stateEffect: false }) {
              Row({ space: 4 }) {
                WorkbenchIcon({ name: this.copied ? 'check' : 'copy', iconSize: 13, color: $r('app.color.text_muted') })
                Text(this.copied ? '已复制' : '复制').fontSize(12).fontColor($r('app.color.text_muted'))
              }
            }.id('message-copy-' + this.message.id).height(32).constraintSize({ minWidth: 44 })
              .padding({ left: 6, right: 6 }).backgroundColor(Color.Transparent)
              .responseRegion({ x: 0, y: -6, width: '100%', height: 44 })
              .accessibilityText(this.copied ? '消息已复制' : '复制这条消息').onClick(() => this.copyMessage())
            Button({ type: ButtonType.Normal, stateEffect: false }) {
              Row({ space: 4 }) {
                WorkbenchIcon({ name: 'fork', iconSize: 14, color: $r('app.color.text_secondary') })
                Text('分叉继续').fontSize(12).fontColor($r('app.color.text_secondary'))
              }
            }.id('message-fork-' + this.message.id).height(32).constraintSize({ minWidth: 44 })
              .padding({ left: 6, right: 6 }).backgroundColor(Color.Transparent)
              .responseRegion({ x: 0, y: -6, width: '100%', height: 44 })
              .enabled(this.forkEnabled).opacity(this.forkEnabled ? 1 : 0.38)
              .accessibilityText(this.forkEnabled ? '从这条消息分叉继续' : '分叉继续，当前不可用')
              .onClick(() => { if (this.forkEnabled) this.onFork(); })
          }.width('100%').height(32).padding({ left: 4 })
        }.width('96%').alignItems(HorizontalAlign.Start).padding({ bottom: 6 })
      }.width('100%').justifyContent(FlexAlign.End)
    } else if (this.message.role === 'system') {
      Text(this.message.text, { controller: this.selections.controller() }).width('100%').fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary'))
        .padding({ top: 3, bottom: 3 }).copyOption(CopyOptions.InApp)
        .onTextSelectionChange((start: number, end: number) => this.selections.changed('text', start, end))
    } else if (this.message.blocks.length > 0 || this.message.error) {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Image($r('app.media.agentgo_brand')).width(18).height(18).objectFit(ImageFit.Contain)
            .borderRadius(4).clip(true).draggable(false).accessibilityLevel('no')
          Text($r('app.string.EntryAbility_label')).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Blank()
          Text(this.message.time).fontSize(11).fontColor($r('app.color.text_muted'))
        }.width('100%')
        ForEach(this.message.blocks, (block: ChatContentBlockState) => {
          ConversationContentBlock({ block: block, onBeforeResize: () => this.onBeforeResize() })
        }, (block: ChatContentBlockState) => block.id)
        if (this.message.error) {
          Text(this.message.error).width('100%').fontSize(12).lineHeight(18).fontColor($r('app.color.error_color'))
        }
        if (assistantReplyText(this.message).trim().length > 0) {
          ConversationReplyActions({ message: this.message })
        }
      }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 2, bottom: 2 })
    }
  }
}
