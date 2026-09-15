import { ChatMessageState, ChatContentBlockState } from '../model/MarkdownPresentation';
import { toolDisplayName, toolInputPreview } from '../model/ConversationPresentation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ConversationContentBlock } from './ConversationContentBlock';

@Component
export struct ConversationProcess {
  @ObjectLink message: ChatMessageState;
  @Prop detailsInline: boolean = true;
  onToggle: () => void = (): void => {};
  onBeforeResize: () => void = (): void => {};

  private activity(): string {
    const latest = this.message.items[this.message.items.length - 1];
    if (!latest) return '';
    if (latest.type === 'toolCall') return toolDisplayName(latest.toolName) + ' ' + toolInputPreview(latest.input);
    if (latest.type === 'thinking') return '正在思考…';
    return latest.text.replace(/\s+/g, ' ').slice(0, 140);
  }

  build() {
    Column({ space: 0 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) {
          if (this.message.running) LoadingProgress().width(14).height(14)
          else WorkbenchIcon({ name: 'history', iconSize: 14, color: $r('app.color.text_muted') })
          Text(this.message.summary).fontSize(12).fontColor($r('app.color.text_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          WorkbenchIcon({ name: this.message.expanded ? 'chevron-down' : 'chevron-right', iconSize: 14 })
        }.width('100%').padding({ left: 2, right: 4 })
      }.id('conversation-process-' + this.message.id).height(44).width('100%').padding(0)
        .backgroundColor(Color.Transparent).accessibilityText(this.message.summary + '，' + (this.message.expanded ? '收起' : '展开'))
        .onClick(() => this.onToggle())
      if (this.message.running && !this.message.expanded) {
        Text(this.activity()).fontSize(12).fontColor($r('app.color.text_muted')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').padding({ left: 22, right: 8, bottom: 6 })
      }
      if (this.message.expanded && this.detailsInline) {
        Column({ space: 8 }) {
          ForEach(this.message.items, (item: ChatContentBlockState) => {
            ConversationContentBlock({ block: item, onBeforeResize: () => this.onBeforeResize() })
          }, (item: ChatContentBlockState) => item.id)
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 14, right: 2, bottom: 8 })
          .border({ width: { left: 1 }, color: $r('app.color.divider_color') })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
