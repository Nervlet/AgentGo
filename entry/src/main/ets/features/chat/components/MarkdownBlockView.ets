import { groupedSelectionCopy, localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';
import { localized } from '../../../shared/i18n/Localization';
import { AppAppearance, defaultAppAppearance } from '../../../core/settings/AppAppearance';
import { MarkdownTableColumn, markdownTableColumns, markdownTableWidths } from '../model/MarkdownTableLayout';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { MarkdownBlockState } from '../model/MarkdownPresentation';
import { MarkdownRun, MarkdownHighlight, MarkdownCell, MarkdownRow } from '../../../vendor/chat-markdown/index';
import { openTerminalLink } from '../../terminal/service/TerminalLinkService';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { ChatTextSelectionOwner } from '../service/ChatTextSelection';

interface MarkdownInlineContent {
  runs: MarkdownRun[];
  header: boolean;
  align: string;
  key: string;
}

@Component
export struct MarkdownBlockView {
  @Prop groupedSelection: boolean = false;
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @ObjectLink block: MarkdownBlockState;
  private codeScroller: Scroller = new Scroller();
  private tableScroller: Scroller = new Scroller();
  @State private copied: boolean = false;
  @State private tableWidth: number = 0;
  @StorageProp('appAppearance') private appearance: AppAppearance = defaultAppAppearance();
  private cachedRows?: MarkdownRow[];
  private columns: MarkdownTableColumn[] = [];
  private columnWidths: number[] = [];
  private cachedWidth: number = -1;
  private cachedScale: number = -1;
  private copiedTimer: number = -1;
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();

  aboutToDisappear(): void {
    this.selections.dispose();
    if (this.copiedTimer !== -1) clearTimeout(this.copiedTimer);
  }
  private notify(message: string): void {
    try { this.getUIContext().getPromptAction().showToast({ message, duration: 2000 }); } catch (_) {}
  }
  private async openLink(value: string): Promise<void> {
    if (!value) return;
    try { await openTerminalLink(this.getUIContext().getHostContext() as common.UIAbilityContext, value); }
    catch (error) { this.notify((error as Error).message); }
  }
  private async copyCode(): Promise<void> {
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.block.code));
      this.copied = true;
      if (this.copiedTimer !== -1) clearTimeout(this.copiedTimer);
      this.copiedTimer = setTimeout((): void => { this.copied = false; this.copiedTimer = -1; }, 1800);
    } catch (_) { this.notify(this.localized($r('app.string.chat_could_not_copy_try_again'))); }
  }
  private syntaxColor(kind: string): ResourceColor {
    if (kind === 'keyword') return $r('app.color.syntax_keyword');
    if (kind === 'string') return $r('app.color.syntax_string');
    if (kind === 'number') return $r('app.color.syntax_number');
    if (kind === 'comment') return $r('app.color.syntax_comment');
    if (kind === 'function') return $r('app.color.syntax_function');
    if (kind === 'type') return $r('app.color.syntax_type');
    if (kind === 'property') return $r('app.color.syntax_property');
    return $r('app.color.text_primary');
  }
  private textSize(): number {
    if (this.block.kind !== 'heading') return ComponentMetrics.typeBody;
    return this.block.level === 1 ? 21 : this.block.level === 2 ? 18 : 16;
  }
  private cellAlignment(value: string): TextAlign {
    return value === 'center' ? TextAlign.Center : value === 'right' ? TextAlign.End : TextAlign.Start;
  }
  private cellWidth(index: number): number {
    const scale = this.appearance.fontSize / 14;
    if (this.cachedRows !== this.block.rows) {
      this.cachedRows = this.block.rows; this.columns = markdownTableColumns(this.block.rows); this.cachedWidth = -1;
    }
    if (this.cachedWidth !== this.tableWidth || this.cachedScale !== scale) {
      this.columnWidths = markdownTableWidths(this.columns, this.tableWidth, scale);
      this.cachedWidth = this.tableWidth; this.cachedScale = scale;
    }
    return this.columnWidths[index] ?? 64 * scale;
  }

  private tableDisplayWidth(): number {
    this.cellWidth(0);
    const contentWidth = this.columnWidths.reduce((sum: number, width: number): number => sum + width, 0) + 1;
    return Math.max(1, Math.min(this.tableWidth + 1, contentWidth));
  }

  // A single object-literal argument keeps streamed runs reactive inside the builder.
  @Builder private inlineText(content: MarkdownInlineContent) {
    Text(undefined, { controller: this.selections.controller(content.key) }) {
      ForEach(content.runs, (part: MarkdownRun) => {
        Span(part.text)
          .fontWeight(part.bold || content.header || this.block.kind === 'heading' ? FontWeight.Medium : FontWeight.Normal)
          .fontStyle(part.italic ? FontStyle.Italic : FontStyle.Normal)
          .fontFamily(part.code ? 'monospace' : 'HarmonyOS Sans')
          .fontColor(part.href ? $r('app.color.syntax_property') : $r('app.color.text_primary'))
          .decoration({ type: part.strike ? TextDecorationType.LineThrough : part.href ? TextDecorationType.Underline : TextDecorationType.None })
          .textBackgroundStyle({ color: part.code ? $r('app.color.selected_background') : Color.Transparent, radius: 3 })
          .onClick(() => { if (part.href) this.openLink(part.href); })
      }, (part: MarkdownRun, index: number) => index + ':' + JSON.stringify(part))
    }.width('100%').fontSize(this.textSize()).lineHeight(this.textSize() + 7)
      .fontColor($r('app.color.text_primary')).textAlign(this.cellAlignment(content.align)).copyOption(CopyOptions.LocalDevice)
      .attributeModifier(this.groupedSelection ? groupedSelectionCopy : localSelectionCopy)
      .onTextSelectionChange((start: number, end: number) => this.selections.changed(content.key, start, end))
      .onDisAppear(() => this.selections.release(content.key))
  }

  @Builder private codeBlock() {
    Column({ space: 0 }) {
      Row({ space: 7 }) {
        WorkbenchIcon({ name: 'terminal', iconSize: 15, color: $r('app.color.text_muted') })
        Text(this.block.language || this.localized($r('app.string.chat_code'))).fontSize(ComponentMetrics.typeCaption).fontFamily('monospace').fontColor($r('app.color.text_secondary'))
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Button({ type: ButtonType.Normal }) {
          ActionLabel({ label: this.copied ? this.localized($r('app.string.chat_copied')) : this.localized($r('app.string.chat_copy')), icon: this.copied ? 'check' : 'copy', textSize: 12, iconSize: 14 })
        }.id('markdown-copy-' + this.block.id).constraintSize({ minWidth: ComponentMetrics.touchSize, minHeight: ComponentMetrics.touchSize }).padding({ left: 8, right: 8 })
          .borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent).accessibilityText(this.localized($r('app.string.chat_copy_code')))
          .onClick(() => this.copyCode())
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding({ left: 10, right: 2 })
        .backgroundColor($r('app.color.component_surface'))
        .border({ width: { bottom: 0.5 }, color: $r('app.color.component_border') })
      Scroll(this.codeScroller) {
        Text(undefined, { controller: this.selections.controller('code') }) {
          ForEach(this.block.highlight, (token: MarkdownHighlight) => {
            Span(token.text).fontColor(this.syntaxColor(token.kind))
          }, (token: MarkdownHighlight, index: number) => index + ':' + token.kind + ':' + token.text)
        }.fontFamily('monospace').fontSize(12).lineHeight(19).copyOption(CopyOptions.LocalDevice)
          .attributeModifier(this.groupedSelection ? groupedSelectionCopy : localSelectionCopy)
          .fontColor($r('app.color.text_primary')).padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .onTextSelectionChange((start: number, end: number) => this.selections.changed('code', start, end))
          .onDisAppear(() => this.selections.release('code'))
      }.id('markdown-code-' + this.block.id).width('100%').scrollable(ScrollDirection.Horizontal)
        .align(Alignment.TopStart).scrollBar(BarState.Auto).scrollBarWidth(3).edgeEffect(EdgeEffect.None)
    }.width('100%').borderRadius(ComponentMetrics.surfaceRadius).clip(true).backgroundColor($r('app.color.component_inset'))
      .border({ width: 0.5, color: $r('app.color.component_border') })
  }

  @Builder private tableBlock() {
    Row() {
      Scroll(this.tableScroller) {
        Column({ space: 0 }) {
          ForEach(this.block.rows, (row: MarkdownRow, rowIndex: number) => {
            Row({ space: 0 }) {
              ForEach(row.cells, (cell: MarkdownCell, cellIndex: number) => {
                Column() { this.inlineText({ runs: cell.runs, header: row.header, align: cell.align,
                  key: 'cell-' + rowIndex + '-' + cellIndex + ':' + JSON.stringify(row) }) }
                  .width(this.cellWidth(cellIndex)).padding(8).alignItems(HorizontalAlign.Start)
              }, (cell: MarkdownCell, index: number) => index + ':' + JSON.stringify(cell))
            }.alignItems(VerticalAlign.Top)
              .backgroundColor(row.header ? $r('app.color.selected_background') : Color.Transparent)
              .border({ width: { bottom: 0.5 }, color: $r('app.color.divider_color') })
          }, (row: MarkdownRow, index: number) => index + ':' + JSON.stringify(row))
        }.backgroundColor($r('app.color.panel_background'))
      }.id('markdown-table-' + this.block.id).width(this.tableDisplayWidth()).scrollable(ScrollDirection.Horizontal)
        .align(Alignment.TopStart).scrollBar(BarState.Auto).scrollBarWidth(3).edgeEffect(EdgeEffect.None)
        .border({ width: 0.5, color: $r('app.color.divider_color') }).borderRadius(6).clip(true)
    }.width('100%').alignItems(VerticalAlign.Top)
      .onAreaChange((_oldArea: Area, area: Area) => { this.tableWidth = Math.max(0, Number(area.width) - 1); })
  }

  build() {
    Row({ space: 6 }) {
      if (this.block.marker) {
        Text(this.block.marker).fontSize(ComponentMetrics.typeBody).lineHeight(21).width(24)
          .fontColor($r('app.color.text_secondary')).textAlign(TextAlign.End)
      }
      Column() {
        if (this.block.kind === 'code') this.codeBlock()
        else if (this.block.kind === 'table') this.tableBlock()
        else if (this.block.kind === 'rule') {
          Divider().color($r('app.color.divider_color')).margin({ top: 6, bottom: 6 })
        } else this.inlineText({ runs: this.block.runs, header: false, align: '', key: 'text' })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').alignItems(VerticalAlign.Top)
      .padding({ left: this.block.indent * 14 + (this.block.quote ? 8 : 0),
        top: this.block.kind === 'heading' ? 5 : 0, bottom: this.block.kind === 'heading' ? 2 : 0 })
      .border({ width: { left: this.block.quote ? 2 : 0 }, color: $r('app.color.divider_color') })
  }
}
