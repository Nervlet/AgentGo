import { ChatContentBlockState } from '../model/MarkdownPresentation';
import { toolDisplayName, toolInputPreview } from '../model/ConversationPresentation';
import { ChatTextSelection, ChatTextSelectionOwner } from '../service/ChatTextSelection';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { MarkdownMessage } from './MarkdownMessage';

@Component
export struct ConversationContentBlock {
  @ObjectLink block: ChatContentBlockState;
  @Prop detailsInline: boolean = true;
  onBeforeResize: () => void = (): void => {};
  onContentChanged: () => void = (): void => {};
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
  aboutToDisappear(): void { this.selections.dispose(); }

  private toggle(): void {
    ChatTextSelection.dismiss(); this.onBeforeResize(); this.block.expanded = !this.block.expanded;
    this.onContentChanged();
  }

  private statusLabel(): string {
    if (this.block.status === 'running') return '运行中';
    if (this.block.status === 'failed') return '失败';
    if (this.block.status === 'interrupted') return '已中断';
    if (this.block.status === 'completed') return '完成';
    return '等待执行';
  }

  @Builder private selectableText(text: string, key: string) {
    Text(text, { controller: this.selections.controller(key) }).width('100%').fontSize(12).lineHeight(18)
      .fontFamily('monospace').fontColor($r('app.color.text_secondary')).copyOption(CopyOptions.InApp)
      .onTextSelectionChange((start: number, end: number) => this.selections.changed(key, start, end))
      .onDisAppear(() => this.selections.release(key))
  }

  @Builder private toolCall() {
    Column({ space: 0 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) {
          if (this.block.status === 'running') LoadingProgress().width(14).height(14)
          else WorkbenchIcon({ name: this.block.status === 'completed' ? 'check' : this.block.status === 'failed' ? 'close' : 'terminal', iconSize: 14,
            color: this.block.status === 'failed' ? $r('app.color.error_color') : $r('app.color.text_muted') })
          Text(toolDisplayName(this.block.toolName)).fontSize(12).fontColor($r('app.color.text_primary')).maxLines(1)
          Text(toolInputPreview(this.block.input)).fontSize(12).fontColor($r('app.color.text_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          Text(this.statusLabel()).fontSize(11).fontColor(this.block.status === 'failed' ? $r('app.color.error_color') : $r('app.color.text_muted'))
          WorkbenchIcon({ name: this.block.expanded ? 'chevron-down' : 'chevron-right', iconSize: 12 })
        }.width('100%').padding({ left: 8, right: 8 })
      }.id('conversation-tool-' + this.block.id).width('100%').height(44).padding(0)
        .backgroundColor(Color.Transparent).accessibilityText(toolDisplayName(this.block.toolName) + '，' + this.statusLabel() + '，' + (this.block.expanded ? '收起详情' : '展开详情'))
        .onClick(() => this.toggle())
      if (this.block.expanded && this.detailsInline) {
        Column({ space: 6 }) {
          if (this.block.input) {
            Text('输入').fontSize(11).fontColor($r('app.color.text_muted'))
            this.selectableText(this.block.input, 'input')
          }
          if (this.block.output) {
            Text('输出预览').fontSize(11).fontColor($r('app.color.text_muted'))
            this.selectableText(this.block.output, 'output')
          } else if (this.block.status !== 'running') {
            Text('没有文本输出').fontSize(12).fontColor($r('app.color.text_muted'))
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 10, right: 10, bottom: 10 })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).borderRadius(10).backgroundColor($r('app.color.panel_background'))
      .border({ width: 1, color: $r('app.color.divider_color') })
  }

  @Builder private thinking() {
    Column() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) {
          WorkbenchIcon({ name: 'agent', iconSize: 14 })
          Text('思考').fontSize(12).fontColor($r('app.color.text_secondary'))
          Text(this.block.text.trim().split('\n')[0]).fontSize(12).fontColor($r('app.color.text_muted'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          WorkbenchIcon({ name: this.block.expanded ? 'chevron-down' : 'chevron-right', iconSize: 12 })
        }.width('100%')
      }.id('conversation-thinking-' + this.block.id).width('100%').height(44).padding(0)
        .backgroundColor(Color.Transparent).accessibilityText(this.block.expanded ? '收起思考内容' : '展开思考内容')
        .onClick(() => this.toggle())
      if (this.block.expanded && this.detailsInline) MarkdownMessage({ source: this.block.text })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    if (this.block.type === 'toolCall') this.toolCall()
    else if (this.block.type === 'thinking') this.thinking()
    else if (this.block.type === 'image' && this.block.imageSource) {
      Image(this.block.imageSource).width('100%').constraintSize({ maxHeight: 320 }).objectFit(ImageFit.Contain)
        .borderRadius(8).accessibilityText('助手返回的图片')
    } else if (this.block.text) {
      if (this.block.status === 'failed') {
        Text(this.block.text).fontSize(12).lineHeight(18).fontColor($r('app.color.error_color')).width('100%')
      } else MarkdownMessage({ source: this.block.text })
    }
  }
}
