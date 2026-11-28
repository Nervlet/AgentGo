import { parseMarkdown } from '../../../vendor/chat-markdown/index';
import { MarkdownBlockState, updateMarkdownBlocks } from '../model/MarkdownPresentation';
import { MarkdownBlockView } from './MarkdownBlockView';

@Component
export struct MarkdownMessage {
  @Prop groupedSelection: boolean = false;
  @Prop @Watch('scheduleParse') source: string = '';
  @State private blocks: MarkdownBlockState[] = [];
  private renderedSource: string = '';
  private parseTimer: number = -1;

  aboutToAppear(): void { this.refresh(); }
  aboutToDisappear(): void { if (this.parseTimer !== -1) clearTimeout(this.parseTimer); this.parseTimer = -1; }
  private scheduleParse(): void {
    if (this.parseTimer !== -1 || this.renderedSource === this.source) return;
    // Throttle: fast streams still render regularly, including the final incomplete fence.
    this.parseTimer = setTimeout((): void => { this.parseTimer = -1; this.refresh(); }, 80);
  }
  private refresh(): void {
    if (this.renderedSource === this.source) return;
    this.renderedSource = this.source;
    this.blocks = updateMarkdownBlocks(this.blocks, parseMarkdown(this.source));
  }
  build() {
    Column({ space: 5 }) {
      ForEach(this.blocks, (block: MarkdownBlockState) => {
        MarkdownBlockView({ groupedSelection: this.groupedSelection, block: block })
      }, (block: MarkdownBlockState) => block.id)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
