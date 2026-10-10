import { ConversationDetail } from './ConversationDetail';
import { AgentDetail } from '../../../core/agent/AgentProtocol';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { presentToolDiff, ToolDiffChunk, ToolDiffPresentation, toolDiffFileName, toolDiffNotice, toolDiffCount } from '../model/ToolDiffPresentation';
import { ToolDiffView } from './ToolDiffView';
import { ChatContentBlockState } from '../model/MarkdownPresentation';
import { toolDisplayName, toolInputPreview } from '../model/ConversationPresentation';
import { ChatTextSelection, ChatTextSelectionOwner } from '../service/ChatTextSelection';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { MarkdownMessage } from './MarkdownMessage';
import { ChatImageAttachment } from './ChatImageAttachment';

@Component
export struct ConversationContentBlock {
  @ObjectLink block: ChatContentBlockState;
  @Prop detailsInline: boolean = true;
  @Prop previewVisible: boolean = false;
  onReadDetail: (ref: string, field: string, offset: number) => Promise<AgentDetail> = async () => { throw new Error('请先连接会话'); };
  onBeforeResize: () => void = (): void => {};
  onContentChanged: () => void = (): void => {};
  private cachedDiffSource: string = '';
  private cachedDiffTruncated: boolean = false;
  private cachedDiff?: ToolDiffPresentation;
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

  private toolIcon(): string {
    if (this.block.diff || this.block.toolName === 'edit' || this.block.toolName === 'write') return 'diff';
    if (this.block.toolName === 'read') return 'file';
    if (this.block.toolName === 'grep' || this.block.toolName === 'find') return 'search';
    if (this.block.toolName === 'ls') return 'folder';
    return 'terminal';
  }

  private toolTarget(): string {
    return this.block.diff ? toolDiffFileName(this.block.diff.path) : toolInputPreview(this.block.input);
  }
  private diffPresentation(): ToolDiffPresentation {
    const diff = this.block.diff;
    if (!diff) return { chunks: [], truncated: false, parsed: false };
    if (!this.cachedDiff || this.cachedDiffSource !== diff.patch || this.cachedDiffTruncated !== diff.truncated) {
      this.cachedDiff = presentToolDiff(diff, this.block.id + ':');
      this.cachedDiffSource = diff.patch; this.cachedDiffTruncated = diff.truncated;
    }
    return this.cachedDiff;
  }
  private diffChunks(): ToolDiffChunk[] { return this.diffPresentation().chunks; }
  private diffNotice(): string {
    return toolDiffNotice(this.block.diff, this.block.status, this.diffPresentation().truncated);
  }
  private accessibilityLabel(): string {
    const diff = this.block.diff;
    return toolDisplayName(this.block.toolName) + '，' + (diff ? diff.path + '，新增 ' + diff.added + ' 行，删除 ' + diff.removed + ' 行，' : '') +
      this.statusLabel() + '，' + (this.block.time ? this.block.time + '，' : '') + (this.block.expanded ? '收起详情' : '展开详情');
  }

  /** The step stamp belongs to the row text; native history without stamps simply renders nothing. */
  @Builder private stepClock() {
    if (this.block.time) Text(this.block.time).fontSize(11).fontColor($r('app.color.text_muted')).flexShrink(0)
  }

  @Builder private selectableText(text: string, key: string) {
    Text(text, { controller: this.selections.controller(key) }).width('100%').fontSize(12).lineHeight(18)
      .fontFamily('monospace').fontColor($r('app.color.text_secondary')).copyOption(CopyOptions.InApp)
      .onTextSelectionChange((start: number, end: number) => this.selections.changed(key, start, end))
      .onDisAppear(() => this.selections.release(key))
  }

  @Builder private toolCall() {
    Column({ space: 0 }) {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Row({ space: 6 }) {
          Row() {
            if (this.block.status === 'running') LoadingProgress().width(14).height(14)
            else WorkbenchIcon({ name: this.toolIcon(), iconSize: 14, color: $r('app.color.text_secondary') })
          }.width(24).height(24).justifyContent(FlexAlign.Center).flexShrink(0)
            .borderRadius(ComponentMetrics.chipRadius).backgroundColor($r('app.color.component_inset'))
          Text(toolDisplayName(this.block.toolName)).fontSize(13).fontColor($r('app.color.text_secondary')).maxLines(1)
            .constraintSize({ maxWidth: '32%' }).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row() {
            Text(this.toolTarget()).fontSize(12).fontFamily('monospace').fontColor($r('app.color.text_secondary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '100%' })
              .padding({ left: 7, right: 7, top: 4, bottom: 4 }).borderRadius(ComponentMetrics.chipRadius)
              .backgroundColor($r('app.color.component_chip'))
          }.layoutWeight(1).justifyContent(FlexAlign.Start)
          if (this.block.diff) {
            Row({ space: 5 }) {
              Text('+' + toolDiffCount(this.block.diff.added)).fontSize(11).fontWeight(FontWeight.Medium).fontColor($r('app.color.success_color'))
              Text('−' + toolDiffCount(this.block.diff.removed)).fontSize(11).fontWeight(FontWeight.Medium).fontColor($r('app.color.error_color'))
            }
          } else if (this.block.status === 'completed') {
            WorkbenchIcon({ name: 'check', iconSize: 13, color: $r('app.color.text_muted') })
          } else if (this.block.status !== 'running') {
            Text(this.statusLabel()).fontSize(12).fontColor(this.block.status === 'failed' ? $r('app.color.error_color') : $r('app.color.text_muted'))
          }
          this.stepClock()
          WorkbenchIcon({ name: this.block.expanded ? 'chevron-down' : 'chevron-right', iconSize: 12 })
        }.width('100%').padding({ left: 8, right: 8 })
      }.id('conversation-tool-' + this.block.id).width('100%').height(44).padding(0)
        .backgroundColor(Color.Transparent).accessibilityText(this.accessibilityLabel())
        .onClick(() => this.toggle())
      if (this.block.expanded && this.detailsInline && this.block.detailRef) {
        ConversationDetail({ block: this.block, onRead: this.onReadDetail, onBeforeResize: this.onBeforeResize, onContentChanged: this.onContentChanged })
      } else if (this.block.expanded && this.detailsInline) {
        Column({ space: 6 }) {
          if (this.block.diff) {
            Text((this.diffPresentation().truncated ? (this.block.diff.patch.trim() ? '部分差异 · ' : '差异预览不可用 · ') : '') + this.block.diff.path).fontSize(11).fontColor($r('app.color.text_muted')).wordBreak(WordBreak.BREAK_ALL)
            ForEach(this.diffChunks(), (chunk: ToolDiffChunk) => { ToolDiffView({ chunk }) }, (chunk: ToolDiffChunk) => chunk.id)
            if (this.diffNotice()) Text(this.diffNotice()).fontSize(11).lineHeight(17).fontColor($r('app.color.text_muted'))
          } else if ((this.block.toolName === 'write' || this.block.toolName === 'edit') && this.diffNotice()) {
            Text(this.diffNotice()).fontSize(11).lineHeight(17).fontColor($r('app.color.text_muted'))
          }
          if (this.block.input && !this.block.diff) {
            Text('输入').fontSize(11).fontColor($r('app.color.text_muted'))
            this.selectableText(this.block.input, 'input')
          }
          if (this.block.output && (!this.block.diff || this.block.status === 'failed')) {
            Text('输出预览').fontSize(11).fontColor($r('app.color.text_muted'))
            this.selectableText(this.block.output, 'output')
          } else if (this.block.status !== 'running' && !this.block.diff) {
            Text('没有文本输出').fontSize(12).fontColor($r('app.color.text_muted'))
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: 10, right: 10, bottom: 10 })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).borderRadius(ComponentMetrics.controlRadius)
      .backgroundColor(this.block.expanded ? $r('app.color.component_inset') : Color.Transparent)
  }

  @Builder private thinking() {
    Column() {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Row({ space: 6 }) {
          Row() {
            Image($r('app.media.agentgo_brand')).width(14).height(14).objectFit(ImageFit.Contain).borderRadius(3).clip(true).draggable(false).accessibilityLevel('no')
          }.width(24).height(24).justifyContent(FlexAlign.Center).flexShrink(0)
            .borderRadius(ComponentMetrics.chipRadius).backgroundColor($r('app.color.component_inset'))
          Text('思考').fontSize(13).fontColor($r('app.color.text_secondary'))
          Text(this.block.text.trim().split('\n')[0]).fontSize(12).fontColor($r('app.color.text_muted'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          this.stepClock()
          WorkbenchIcon({ name: this.block.expanded ? 'chevron-down' : 'chevron-right', iconSize: 12 })
        }.width('100%').padding({ left: 8, right: 8 })
      }.id('conversation-thinking-' + this.block.id).width('100%').height(44).padding(0)
        .backgroundColor(Color.Transparent).accessibilityText(this.block.expanded ? '收起思考内容' : '展开思考内容')
        .onClick(() => this.toggle())
      if (this.block.expanded && this.detailsInline && this.block.detailRef) ConversationDetail({ block: this.block, onRead: this.onReadDetail, onBeforeResize: this.onBeforeResize, onContentChanged: this.onContentChanged })
      else if (this.block.expanded && this.detailsInline) MarkdownMessage({ source: this.block.text })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder private processNote() {
    Column() {
      Button({ type: ButtonType.Normal, stateEffect: false }) {
        Row({ space: 6 }) {
          Row() {
            WorkbenchIcon({ name: this.block.status === 'failed' ? 'close' : 'history', iconSize: 14 })
          }.width(24).height(24).justifyContent(FlexAlign.Center).flexShrink(0)
            .borderRadius(ComponentMetrics.chipRadius).backgroundColor($r('app.color.component_inset'))
          Text(this.previewVisible ? (this.block.expanded ? '收起完整内容' : '查看完整内容') :
            this.block.text.replace(/\s+/g, ' ')).fontSize(12).maxLines(1)
            .fontColor(this.block.status === 'failed' ? $r('app.color.error_color') : $r('app.color.text_secondary'))
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          this.stepClock()
          WorkbenchIcon({ name: this.block.expanded ? 'chevron-down' : 'chevron-right', iconSize: 12 })
        }.width('100%').padding({ left: 8, right: 8 })
      }.id('conversation-process-note-' + this.block.id).width('100%').height(44).padding(0)
        .backgroundColor(Color.Transparent).accessibilityText(this.previewVisible ? (this.block.expanded ? '收起完整内容' : '查看完整内容') :
          this.block.expanded ? '收起过程说明' : '展开过程说明')
        .onClick(() => this.toggle())
      if (this.block.expanded && this.detailsInline && this.block.detailRef) ConversationDetail({ block: this.block, onRead: this.onReadDetail, onBeforeResize: this.onBeforeResize, onContentChanged: this.onContentChanged })
      else if (this.block.expanded && !this.block.detailRef) MarkdownMessage({ source: this.block.text })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    if (this.block.type === 'toolCall') this.toolCall()
    else if (this.block.type === 'thinking') this.thinking()
    else if (this.block.detailRef && this.block.type === 'text') this.processNote()
    else if (this.block.type === 'image') {
      ChatImageAttachment({ imageId: this.block.id, name: '会话图片', source: this.block.imageSource,
        detailRef: this.block.detailRef, onRead: this.onReadDetail, tileSize: 160, imageFit: ImageFit.Contain })
    } else if (this.block.text) {
      if (this.block.status === 'failed') {
        Text(this.block.text).fontSize(12).lineHeight(18).fontColor($r('app.color.error_color')).width('100%')
      } else MarkdownMessage({ source: this.block.text })
    }
  }
}
