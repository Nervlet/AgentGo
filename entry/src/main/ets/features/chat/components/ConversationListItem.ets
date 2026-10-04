import { ConversationDetail } from './ConversationDetail';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { AgentDetail } from '../../../core/agent/AgentProtocol';
import { ToolDiffView } from './ToolDiffView';
import { ConversationListRow } from '../model/ConversationListData';
import { ConversationMessage } from './ConversationMessage';
import { ConversationReplyActions } from './ConversationReplyActions';
import { ConversationProcess } from './ConversationProcess';
import { ConversationContentBlock } from './ConversationContentBlock';
import { MarkdownBlockView } from './MarkdownBlockView';
import { ChatTextSelectionOwner } from '../service/ChatTextSelection';

@Component
export struct ConversationListItem {
  @ObjectLink row: ConversationListRow;
  @Prop forkEnabled: boolean = false;
  onFork: () => void = () => {};
  onFeedback: (message: string) => void = () => {};
  @Prop feedbackBusy: boolean = false;
  onReadDetail: (ref: string, field: string, offset: number) => Promise<AgentDetail> = async () => { throw new Error('请先连接会话'); };
  onBeforeResize: () => void = () => {};
  onToggleProcess: () => void = () => {};
  onOpenProcessFile: (path: string) => void = () => {};
  onContentChanged: () => void = () => {};
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
  aboutToDisappear(): void { this.selections.dispose(); }
  build() {
    Column() {
      if (this.row.kind === 'message') {
        ConversationMessage({ message: this.row.message, forkEnabled: this.forkEnabled, onFork: () => this.onFork(),
          feedbackBusy: this.feedbackBusy, onFeedback: this.onFeedback, onReadDetail: this.onReadDetail, onBeforeResize: () => this.onBeforeResize() })
      } else if (this.row.kind === 'header') {
        Row({ space: 6 }) {
          Image($r('app.media.agentgo_brand')).width(18).height(18).objectFit(ImageFit.Contain)
            .borderRadius(4).clip(true).draggable(false).accessibilityLevel('no')
          Text($r('app.string.EntryAbility_label')).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Blank()
          Text(this.row.message.time).fontSize(11).fontColor($r('app.color.text_muted'))
        }.width('100%').padding({ top: 2 })
      } else if (this.row.kind === 'replyActions') {
        ConversationReplyActions({ message: this.row.message })
      } else if (this.row.kind === 'process') {
        ConversationProcess({ message: this.row.message, onReadDetail: this.onReadDetail, detailsInline: false,
          onToggle: () => this.onToggleProcess(), onOpenFile: (path: string) => this.onOpenProcessFile(path), onBeforeResize: () => this.onBeforeResize(), onContentChanged: () => this.onContentChanged() })
      } else if (this.row.kind === 'markdown' && this.row.markdown) {
        MarkdownBlockView({ block: this.row.markdown })
      } else if (this.row.kind === 'toolDiff' && this.row.diff) {
        ToolDiffView({ chunk: this.row.diff })
      } else if (this.row.kind === 'toolNote') {
        Text(this.row.text).width('100%').fontSize(11).lineHeight(17).fontColor($r('app.color.text_muted'))
          .padding({ left: 8, right: 8, top: 2, bottom: 2 }).wordBreak(WordBreak.BREAK_ALL)
      } else if (this.row.kind === 'detail' && this.row.content) {
        ConversationDetail({ block: this.row.content, onRead: this.onReadDetail, onBeforeResize: this.onBeforeResize, onContentChanged: this.onContentChanged })
      } else if (this.row.kind === 'content' && this.row.content) {
        ConversationContentBlock({ block: this.row.content, onReadDetail: this.onReadDetail, detailsInline: false,
          onBeforeResize: () => this.onBeforeResize(), onContentChanged: () => this.onContentChanged() })
      } else if (this.row.text) {
        Text(this.row.text, { controller: this.selections.controller() }).width('100%').fontSize(12).lineHeight(18)
          .fontFamily(this.row.kind === 'toolText' ? 'monospace' : 'HarmonyOS Sans')
          .fontColor(this.row.kind === 'error' ? $r('app.color.error_color') : $r('app.color.text_secondary'))
          .copyOption(CopyOptions.InApp)
          .onTextSelectionChange((start: number, end: number) => this.selections.changed('text', start, end))
        if (this.row.kind === 'error') {
          Button(this.feedbackBusy ? '反馈中…' : '一键反馈', { type: ButtonType.Normal }).id('message-feedback-' + this.row.message.id)
            .constraintSize({ minHeight: ComponentMetrics.touchSize }).fontSize(ComponentMetrics.typeCaption)
            .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
            .enabled(!this.feedbackBusy).accessibilityDescription('上传脱敏错误和运行信息以协助排查')
            .onClick(() => this.onFeedback(this.row.text))
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
      .padding({ left: this.row.inset ? 10 : 0, right: this.row.inset ? 2 : 0, bottom: 5 })
      .border({ width: { left: this.row.inset ? 0.5 : 0 }, color: $r('app.color.subtle_border') })
  }
}
