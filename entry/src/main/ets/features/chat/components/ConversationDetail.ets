import { groupedSelectionCopy, localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';
import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { ToolDiffView } from './ToolDiffView';
import { presentToolDiff, ToolDiffChunk } from '../model/ToolDiffPresentation';
import { AgentDetail } from '../../../core/agent/AgentProtocol';
import { ChatContentBlockState } from '../model/MarkdownPresentation';
import { ChatTextSelectionOwner } from '../service/ChatTextSelection';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';

/** Detail pages are disposable UI state. The complete value stays in Pi's session file. */
@Component
export struct ConversationDetail {
  @Prop groupedSelection: boolean = false;
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @ObjectLink block: ChatContentBlockState;
  onRead: (ref: string, field: string, offset: number) => Promise<AgentDetail> = async () => { throw new Error(this.localized($r('app.string.chat_connect_to_the_chat_first'))); };
  onBeforeResize: () => void = () => {};
  onContentChanged: () => void = () => {};
  @State private field: string = 'output';
  @State private text: string = '';
  @State private error: string = '';
  @State private busy: boolean = false;
  @State private pageOffset: number = 0;
  @State private nextOffset: number = 0;
  @State private hasMore: boolean = false;
  @State private imageSource: string = '';
  @State private diffChunks: ToolDiffChunk[] = [];
  @State private diffPath: string = '';
  private epoch: number = 0;
  private offsets: number[] = [];
  private requestedOffset: number = 0;
  private requestedDirection: string = '';
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
  aboutToAppear(): void { this.field = this.block.diff ? 'diff' : 'output'; this.load(0); }
  aboutToDisappear(): void { this.epoch += 1; this.selections.dispose(); }
  private async load(offset: number, direction: string = ''): Promise<void> {
    this.requestedOffset = offset; this.requestedDirection = direction;
    const epoch = ++this.epoch; this.busy = true; this.error = '';
    try {
      let result = await this.onRead(this.block.detailRef, this.field, offset);
      if (epoch !== this.epoch) return;
      let image = result.mimeType ? result.text : '';
      while (result.mimeType && result.hasMore) {
        result = await this.onRead(this.block.detailRef, this.field, result.nextOffset);
        if (epoch !== this.epoch) return;
        image += result.text;
      }
      this.onBeforeResize();
      this.text = image ? '' : result.text;
      this.imageSource = image ? 'data:' + result.mimeType + ';base64,' + image : '';
      if (direction === 'next') this.offsets.push(this.pageOffset);
      else if (direction === 'previous') this.offsets.pop();
      this.pageOffset = offset; this.nextOffset = result.nextOffset; this.hasMore = result.hasMore;
      this.diffPath = this.field === 'diff' ? result.diff?.path ?? '' : '';
      this.diffChunks = this.field === 'diff' && result.diff ? presentToolDiff({ path: result.diff.path, patch: result.text, added: result.diff.added, removed: result.diff.removed, truncated: result.hasMore || offset > 0 || result.diff.truncated }, this.block.id + ':detail:').chunks : [];
      this.onContentChanged();
    } catch (error) { if (epoch === this.epoch) this.error = (error as Error).message; }
    finally { if (epoch === this.epoch) this.busy = false; }
  }
  private select(field: string): void {
    if (this.field === field) return;
    this.field = field; this.offsets = []; this.pageOffset = 0; this.hasMore = false;
    this.text = ''; this.imageSource = ''; this.diffChunks = []; this.load(0);
  }
  private next(): void { this.load(this.nextOffset, 'next'); }
  private previous(): void { this.load(this.offsets[this.offsets.length - 1] ?? 0, 'previous'); }
  @Builder private fieldButton(label: string, field: string) {
    Button(label, { type: ButtonType.Normal }).constraintSize({ minHeight: ComponentMetrics.touchSize }).layoutWeight(1)
      .backgroundColor(Color.Transparent).fontSize(ComponentMetrics.typeCaption)
      .fontColor(this.field === field ? $r('app.color.text_primary') : $r('app.color.text_muted'))
      .fontWeight(this.field === field ? FontWeight.Medium : FontWeight.Regular)
      .onClick(() => this.select(field))
  }
  build() {
    Column({ space: ComponentMetrics.spaceSm }) {
      if (this.block.type === 'toolCall') {
        Row() {
          this.fieldButton(this.localized($r('app.string.chat_input')), 'input')
          this.fieldButton(this.localized($r('app.string.chat_output')), 'output')
          if (this.block.diff) this.fieldButton(this.localized($r('app.string.chat_file_diff')), 'diff')
        }.width('100%')
      }
      if (this.busy) LoadingProgress().width(ComponentMetrics.iconAction).height(ComponentMetrics.iconAction)
      if (this.error) {
        FormFeedback({ message: this.error, error: true })
        FormAction({ label: this.localized($r('app.string.chat_reload')), quiet: true,
          onAction: () => { this.load(this.requestedOffset, this.requestedDirection); } })
      } else if (this.imageSource) {
        Image(this.imageSource).width('100%').constraintSize({ maxHeight: 360 }).objectFit(ImageFit.Contain)
          .accessibilityText(this.localized($r('app.string.chat_image_in_chat')))
      } else if (this.diffChunks.length > 0) {
        Text(this.diffPath).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')).wordBreak(WordBreak.BREAK_ALL)
        ForEach(this.diffChunks, (chunk: ToolDiffChunk) => {
          ToolDiffView({ groupedSelection: this.groupedSelection, chunk })
        }, (chunk: ToolDiffChunk) => chunk.id)
      } else if (this.text) {
        Text(this.text, { controller: this.selections.controller() }).width('100%')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontFamily('monospace').wordBreak(WordBreak.BREAK_ALL)
          .fontColor($r('app.color.text_secondary')).copyOption(CopyOptions.LocalDevice)
          .attributeModifier(this.groupedSelection ? groupedSelectionCopy : localSelectionCopy)
          .onTextSelectionChange((start: number, end: number) => this.selections.changed('text', start, end))
      } else if (!this.busy) Text($r('app.string.chat_no_text_content')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
      if (this.pageOffset > 0 || this.hasMore) {
        Row() {
          Button(this.localized($r('app.string.chat_previous_section')), { type: ButtonType.Normal }).constraintSize({ minHeight: ComponentMetrics.touchSize }).layoutWeight(1).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.text_secondary')).enabled(!this.busy && this.pageOffset > 0).onClick(() => this.previous())
          Button(this.localized($r('app.string.chat_next_section')), { type: ButtonType.Normal }).constraintSize({ minHeight: ComponentMetrics.touchSize }).layoutWeight(1).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.text_secondary')).enabled(!this.busy && this.hasMore).onClick(() => this.next())
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ left: ComponentMetrics.spaceSm, right: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
  }
}
