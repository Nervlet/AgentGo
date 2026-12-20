import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { ChatMessageState } from '../model/MarkdownPresentation';

@Component
export struct ConversationAuthor {
  @ObjectLink message: ChatMessageState;
  @Prop generated: boolean = true;

  build() {
    Row({ space: M.spaceSm }) {
      Image($r('app.media.agentgo_brand')).width(M.workbenchIcon).height(M.workbenchIcon).objectFit(ImageFit.Contain)
        .borderRadius(M.spaceXs).clip(true).draggable(false).accessibilityLevel('no')
      Text($r('app.string.EntryAbility_label')).fontSize(M.typeBody).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
      if (this.generated) {
        Text($r('app.string.chat_ai_generated')).id('ai-generated-' + this.message.id)
          .fontSize(M.typeCaption).fontColor($r('app.color.workbench_secondary'))
      }
      Text(this.message.time).fontSize(M.sessionTime).fontColor($r('app.color.workbench_muted'))
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
    }.width('100%').constraintSize({ minHeight: M.lineBody })
  }
}
