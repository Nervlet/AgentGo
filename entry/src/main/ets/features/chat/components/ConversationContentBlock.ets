import { groupedSelectionCopy, localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';
import { localized } from '../../../shared/i18n/Localization';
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
  @Prop groupedSelection: boolean = false;
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @ObjectLink block: ChatContentBlockState;
  @Prop detailsInline: boolean = true;
  @Prop previewVisible: boolean = false;
  onReadDetail: (ref: string, field: string, offset: number) => Promise<AgentDetail> = async () => { throw new Error(this.localized($r('app.string.chat_connect_to_the_chat_first'))); };
  onBeforeResize: () => void = (): void => {};
  onContentChanged: () => void = (): void => {};
  private cachedDiffSource: string = '';
  private cachedDiffLanguage: number = -1;
  private cachedDiffTruncated: boolean = false;
  private cachedDiff?: ToolDiffPresentation;
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
  aboutToDisappear(): void { this.selections.dispose(); }

  private toggle(): void {
    ChatTextSelection.dismiss(); this.onBeforeResize(); this.block.expanded = !this.block.expanded;
    this.onContentChanged();
  }

  private statusLabel(): string {
    if (this.block.status === 'running') return this.localized($r('app.string.chat_running'));
    if (this.block.status === 'failed') return this.localized($r('app.string.chat_failed'));
    if (this.block.status === 'interrupted') return this.localized($r('app.string.chat_interrupted'));
    if (this.block.status === 'completed') return this.localized($r('app.string.chat_completed'));
    return this.localized($r('app.string.chat_waiting_to_run'));
  }

  private toolLabel(): string { this.appLanguageRevision; return toolDisplayName(this.block.toolName); }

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
    if (!this.cachedDiff || this.cachedDiffSource !== diff.patch || this.cachedDiffTruncated !== diff.truncated || this.cachedDiffLanguage !== this.appLanguageRevision) {
      this.cachedDiff = presentToolDiff(diff, this.block.id + ':');
      this.cachedDiffLanguage = this.appLanguageRevision;
      this.cachedDiffSource = diff.patch; this.cachedDiffTruncated = diff.truncated;
    }
    return this.cachedDiff;
  }
  private diffChunks(): ToolDiffChunk[] { return this.diffPresentation().chunks; }
  private diffNotice(): string {
    this.appLanguageRevision;
    return toolDiffNotice(this.block.diff, this.block.status, this.diffPresentation().truncated);
  }
  private accessibilityLabel(): string {
    const diff = this.block.diff;
    return toolDisplayName(this.block.toolName) + ', ' + (diff ? diff.path + this.localized($r('app.string.chat_added')) + diff.added + this.localized($r('app.string.chat_lines_removed')) + diff.removed + this.localized($r('app.string.chat_lines')) : '') +
      this.statusLabel() + ', ' + (this.block.time ? this.block.time + ', ' : '') + (this.block.expanded ? this.localized($r('app.string.chat_collapse_details')) : this.localized($r('app.string.chat_expand_details')));
  }

  /** The step stamp belongs to the row text; native history without stamps simply renders nothing. */
  @Builder private stepClock() {
    if (this.block.time) Text(this.block.time).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).flexShrink(0)
  }

  @Builder private selectableText(text: string, key: string) {
    Text(text, { controller: this.selections.controller(key) }).width('100%').fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
      .fontFamily('monospace').fontColor($r('app.color.text_secondary')).copyOption(CopyOptions.LocalDevice)
      .attributeModifier(this.groupedSelection ? groupedSelectionCopy : localSelectionCopy)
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
          Text(this.toolLabel()).fontSize(13).fontColor($r('app.color.text_secondary')).maxLines(1)
            .constraintSize({ maxWidth: '32%' }).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row() {
            Text(this.toolTarget()).fontSize(ComponentMetrics.typeCaption).fontFamily('monospace').fontColor($r('app.color.text_secondary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '100%' })
              .padding({ left: 7, right: 7, top: 4, bottom: 4 }).borderRadius(ComponentMetrics.chipRadius)
              .backgroundColor($r('app.color.component_chip'))
          }.layoutWeight(1).justifyContent(FlexAlign.Start)
          if (this.block.diff) {
            Row({ space: 5 }) {
              Text('+' + toolDiffCount(this.block.diff.added)).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.success_color'))
              Text('−' + toolDiffCount(this.block.diff.removed)).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.error_color'))
            }
          } else if (this.block.status === 'completed') {
            WorkbenchIcon({ name: 'check', iconSize: 13, color: $r('app.color.text_muted') })
          } else if (this.block.status !== 'running') {
            Text(this.statusLabel()).fontSize(ComponentMetrics.typeCaption).fontColor(this.block.status === 'failed' ? $r('app.color.error_color') : $r('app.color.text_muted'))
          }
          this.stepClock()
          WorkbenchIcon({ name: this.block.expanded ? 'chevron-down' : 'chevron-right', iconSize: 12 })
        }.width('100%').padding({ left: 8, right: 8 })
      }.id('conversation-tool-' + this.block.id).width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding(0)
        .backgroundColor(Color.Transparent).accessibilityText(this.accessibilityLabel())
        .onClick(() => this.toggle())
      if (this.block.expanded && this.detailsInline && this.block.detailRef) {
        ConversationDetail({ block: this.block, groupedSelection: this.groupedSelection, onRead: this.onReadDetail,
          onBeforeResize: this.onBeforeResize, onContentChanged: this.onContentChanged })
      } else if (this.block.expanded && this.detailsInline) {
        Column({ space: 6 }) {
          if (this.block.diff) {
            Text((this.diffPresentation().truncated ? (this.block.diff.patch.trim() ? this.localized($r('app.string.chat_partial_diff')) : this.localized($r('app.string.chat_diff_preview_unavailable'))) : '') + this.block.diff.path).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).wordBreak(WordBreak.BREAK_ALL)
            ForEach(this.diffChunks(), (chunk: ToolDiffChunk) => {
              ToolDiffView({ chunk, groupedSelection: this.groupedSelection })
            }, (chunk: ToolDiffChunk) => chunk.id)
            if (this.diffNotice()) Text(this.diffNotice()).fontSize(ComponentMetrics.typeCaption).lineHeight(17).fontColor($r('app.color.text_muted'))
          } else if ((this.block.toolName === 'write' || this.block.toolName === 'edit') && this.diffNotice()) {
            Text(this.diffNotice()).fontSize(ComponentMetrics.typeCaption).lineHeight(17).fontColor($r('app.color.text_muted'))
          }
          if (this.block.input && !this.block.diff) {
            Text($r('app.string.chat_input')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
            this.selectableText(this.block.input, 'input')
          }
          if (this.block.output && (!this.block.diff || this.block.status === 'failed')) {
            Text($r('app.string.chat_output_preview')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
            this.selectableText(this.block.output, 'output')
          } else if (this.block.status !== 'running' && !this.block.diff) {
            Text($r('app.string.chat_no_text_output')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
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
          Text($r('app.string.chat_thinking')).fontSize(13).fontColor($r('app.color.text_secondary'))
          Text(this.block.text.trim().split('\n')[0]).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          this.stepClock()
          WorkbenchIcon({ name: this.block.expanded ? 'chevron-down' : 'chevron-right', iconSize: 12 })
        }.width('100%').padding({ left: 8, right: 8 })
      }.id('conversation-thinking-' + this.block.id).width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding(0)
        .backgroundColor(Color.Transparent).accessibilityText(this.block.expanded ? this.localized($r('app.string.chat_collapse_reasoning')) : this.localized($r('app.string.chat_expand_reasoning')))
        .onClick(() => this.toggle())
      if (this.block.expanded && this.detailsInline && this.block.detailRef) {
        ConversationDetail({ block: this.block, groupedSelection: this.groupedSelection, onRead: this.onReadDetail,
          onBeforeResize: this.onBeforeResize, onContentChanged: this.onContentChanged })
      } else if (this.block.expanded && this.detailsInline) {
        MarkdownMessage({ source: this.block.text, groupedSelection: this.groupedSelection })
      }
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
          Text(this.previewVisible ? (this.block.expanded ? this.localized($r('app.string.chat_collapse_full_content')) : this.localized($r('app.string.chat_view_full_content'))) :
            this.block.text.replace(/\s+/g, ' ')).fontSize(ComponentMetrics.typeCaption).maxLines(1)
            .fontColor(this.block.status === 'failed' ? $r('app.color.error_color') : $r('app.color.text_secondary'))
            .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          this.stepClock()
          WorkbenchIcon({ name: this.block.expanded ? 'chevron-down' : 'chevron-right', iconSize: 12 })
        }.width('100%').padding({ left: 8, right: 8 })
      }.id('conversation-process-note-' + this.block.id).width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding(0)
        .backgroundColor(Color.Transparent).accessibilityText(this.previewVisible ? (this.block.expanded ? this.localized($r('app.string.chat_collapse_full_content')) : this.localized($r('app.string.chat_view_full_content'))) :
          this.block.expanded ? this.localized($r('app.string.chat_collapse_progress_details')) : this.localized($r('app.string.chat_expand_progress_details')))
        .onClick(() => this.toggle())
      if (this.block.expanded && this.detailsInline && this.block.detailRef) {
        ConversationDetail({ block: this.block, groupedSelection: this.groupedSelection, onRead: this.onReadDetail,
          onBeforeResize: this.onBeforeResize, onContentChanged: this.onContentChanged })
      } else if (this.block.expanded && !this.block.detailRef) {
        MarkdownMessage({ source: this.block.text, groupedSelection: this.groupedSelection })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    if (this.block.type === 'toolCall') this.toolCall()
    else if (this.block.type === 'thinking') this.thinking()
    else if (this.block.detailRef && this.block.type === 'text') this.processNote()
    else if (this.block.type === 'image') {
      Column({ space: ComponentMetrics.spaceSm }) {
        if (this.block.artifactMode) Text(this.block.text).fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody)
          .fontColor($r('app.color.text_primary'))
        ChatImageAttachment({ imageId: this.block.id, name: this.block.text || this.localized($r('app.string.chat_chat_image')),
          source: this.block.imageSource, detailRef: this.block.detailRef, onRead: this.onReadDetail, tileSize: 160, imageFit: ImageFit.Contain })
      }.alignItems(HorizontalAlign.Start)
    } else if (this.block.text) {
      if (this.block.status === 'failed') {
        Text(this.block.text).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.error_color')).width('100%')
      } else MarkdownMessage({ source: this.block.text, groupedSelection: this.groupedSelection })
    }
  }
}
