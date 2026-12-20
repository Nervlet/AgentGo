import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { ChatMessageState } from '../model/MarkdownPresentation';
import { toolDisplayName, toolInputPreview } from '../model/ConversationPresentation';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';

/** Process contents use the main virtualized list, not a height-limited nested viewport. */
@Component
export struct ConversationProcess {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @ObjectLink message: ChatMessageState;
  onToggle: () => void = (): void => {};

  private activity(): string {
    this.appLanguageRevision;
    const latest = this.message.items[this.message.items.length - 1];
    if (!latest) return '';
    if (latest.type === 'toolCall') return toolDisplayName(latest.toolName) + ' ' + toolInputPreview(latest.input);
    if (latest.type === 'thinking') return this.localized($r('app.string.chat_thinking_102'));
    return latest.text.replace(/\s+/g, ' ').slice(0, 140);
  }

  build() {
    Column({ space: 0 }) {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Row({ space: ComponentMetrics.spaceSm }) {
          if (this.message.running) LoadingProgress().width(ComponentMetrics.iconInline).height(ComponentMetrics.iconInline)
          else WorkbenchIcon({ name: 'history', iconSize: ComponentMetrics.iconInline })
          Text(this.message.summary).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.workbench_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
          WorkbenchIcon({ name: this.message.expanded ? 'chevron-down' : 'chevron-right',
            iconSize: ComponentMetrics.iconSmall, color: $r('app.color.workbench_muted') })
        }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
          .padding({ right: ComponentMetrics.spaceXs })
      }.id('conversation-process-' + this.message.id).constraintSize({ minHeight: ComponentMetrics.touchSize }).width('100%').padding(0)
        .backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius).hoverEffect(HoverEffect.Highlight)
        .accessibilityText(this.message.summary + ', ' + this.localized(this.message.expanded ? $r('app.string.chat_collapse') : $r('app.string.chat_expand')))
        .onClick(() => this.onToggle())
      if (this.message.running && !this.message.expanded) {
        Text(this.activity()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%').padding({ left: 22, right: 8, bottom: 6 })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).borderRadius(ComponentMetrics.surfaceRadius)
  }
}
