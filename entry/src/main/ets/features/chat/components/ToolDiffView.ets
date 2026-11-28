import { groupedSelectionCopy, localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';
import { localized } from '../../../shared/i18n/Localization';
import { ToolDiffChunk, ToolDiffLine } from '../model/ToolDiffPresentation';
import { AppAppearance, defaultAppAppearance } from '../../../core/settings/AppAppearance';
import { ChatTextSelectionOwner } from '../service/ChatTextSelection';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';

/** One small, lazy-mounted hunk slice. Horizontal scrolling never captures vertical transcript scrolling. */
@Component
export struct ToolDiffView {
  @Prop groupedSelection: boolean = false;
  // Parsed chunks are immutable snapshots, replaced only when this tool result changes.
  @Prop chunk: ToolDiffChunk = new ToolDiffChunk('', '', []);
  @State private availableWidth: number = 280;
  @StorageProp('appAppearance') private appearance: AppAppearance = defaultAppAppearance();
  private scroller: Scroller = new Scroller();
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
  aboutToDisappear(): void { this.selections.dispose(); }

  private gutterWidth(): number {
    const digits = this.chunk.lines.reduce((count: number, line: ToolDiffLine): number =>
      Math.max(count, line.oldLine.length, line.newLine.length), 1);
    return Math.max(25, digits * 7 + 8) * this.appearance.fontSize / 14;
  }
  private contentWidth(): number {
    return Math.max(this.availableWidth, this.chunk.columns * 7.5 * this.appearance.fontSize / 14 + this.gutterWidth() * 2 + 30);
  }
  private lineColor(kind: string): ResourceColor {
    if (kind === 'add') return $r('app.color.success_color');
    if (kind === 'remove') return $r('app.color.error_color');
    return kind === 'meta' ? $r('app.color.text_muted') : $r('app.color.text_secondary');
  }
  private lineBackground(kind: string): ResourceColor {
    return kind === 'add' ? $r('app.color.diff_added_background') : kind === 'remove' ? $r('app.color.diff_removed_background') : Color.Transparent;
  }
  build() {
    Column({ space: 0 }) {
      Row({ space: 7 }) {
        WorkbenchIcon({ name: 'diff', iconSize: 14, color: $r('app.color.text_muted') })
        Text(this.chunk.header).fontSize(12).fontFamily('monospace').fontColor($r('app.color.text_secondary'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        if (this.contentWidth() > this.availableWidth + 1) {
          Text($r('app.string.chat_swipe_horizontally')).fontSize(12).fontColor($r('app.color.text_muted'))
        }
      }.width('100%').padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor($r('app.color.component_surface'))
        .border({ width: { bottom: 0.5 }, color: $r('app.color.component_border') })
      Scroll(this.scroller) {
        Column({ space: 0 }) {
          ForEach(this.chunk.lines, (line: ToolDiffLine) => {
            Row({ space: 0 }) {
              Text(line.oldLine).width(this.gutterWidth()).textAlign(TextAlign.End)
                .fontSize(11).fontFamily('monospace').fontColor($r('app.color.text_muted')).padding({ right: 5 })
              Text(line.newLine).width(this.gutterWidth()).textAlign(TextAlign.End)
                .fontSize(11).fontFamily('monospace').fontColor($r('app.color.text_muted')).padding({ right: 5 })
              Text(line.kind === 'add' ? '+' : line.kind === 'remove' ? '−' : ' ').width(18).fontSize(12)
                .fontFamily('monospace').fontColor(this.lineColor(line.kind)).textAlign(TextAlign.Center)
              Text(line.text || ' ', { controller: this.selections.controller(line.id) }).fontSize(12).lineHeight(20)
                .fontFamily('monospace').fontColor(this.lineColor(line.kind)).maxLines(1).layoutWeight(1)
                .copyOption(CopyOptions.LocalDevice)
                .attributeModifier(this.groupedSelection ? groupedSelectionCopy : localSelectionCopy)
                .onTextSelectionChange((start: number, end: number) => this.selections.changed(line.id, start, end))
                .onDisAppear(() => this.selections.release(line.id))
            }.width('100%').constraintSize({ minHeight: 22 }).padding({ right: 8 })
              .backgroundColor(this.lineBackground(line.kind))
          }, (line: ToolDiffLine) => line.id + ':' + line.kind + ':' + line.oldLine + ':' + line.newLine + ':' + line.text)
        }.width(this.contentWidth()).alignItems(HorizontalAlign.Start).padding({ top: 3, bottom: 3 })
      }.id('tool-diff-' + this.chunk.id).width('100%').scrollable(ScrollDirection.Horizontal)
        .align(Alignment.TopStart).scrollBar(BarState.Auto).scrollBarWidth(3).edgeEffect(EdgeEffect.None)
    }.width('100%').borderRadius(ComponentMetrics.surfaceRadius).clip(true).backgroundColor($r('app.color.component_inset'))
      .border({ width: 0.5, color: $r('app.color.component_border') })
      .onAreaChange((_oldArea: Area, area: Area) => { this.availableWidth = Math.max(1, Number(area.width) - 1); })
  }
}
