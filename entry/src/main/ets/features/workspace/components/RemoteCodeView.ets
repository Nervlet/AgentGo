import { localSelectionCopy } from '../../../shared/components/LocalSelectionCopy';
import { localized } from '../../../shared/i18n/Localization';
import { WorkspaceListData } from '../model/WorkspaceListData';
import { pasteboard } from '@kit.BasicServicesKit';
import { highlightCode, MarkdownHighlight } from '../../../vendor/chat-markdown/index';
import { DiffLine } from '../model/WorkspaceModels';
import { FormAction } from '../../../shared/components/FormAction';
import { IconButton } from '../../../shared/components/IconButton';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { ChatTextSelectionOwner } from '../../chat/service/ChatTextSelection';
interface CodeRow { number: string; runs: MarkdownHighlight[]; }
@Component
export struct RemoteCodeView {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop @Watch('prepare') text: string = '';
  @Prop @Watch('prepare') language: string = '';
  @Prop @Watch('resetPosition') identity: string = '';
  @Prop @Watch('prepareDiff') lines: DiffLine[] = [];
  @Prop diffMode: boolean = false;
  @Prop selected: number = -1;
  @Prop canQuote: boolean = false;
  onSelect: (index: number) => void = () => {};
  onQuote: (side: boolean) => void = () => {};
  private rows: WorkspaceListData<CodeRow> = new WorkspaceListData<CodeRow>();
  private diffRows: WorkspaceListData<DiffLine> = new WorkspaceListData<DiffLine>();
  @State private diffContentWidth: number = 300;
  @State private contentWidth: number = 400;
  @State private viewportWidth: number = 300;
  private horizontal: Scroller = new Scroller();
  private vertical: Scroller = new Scroller();
  private selections: ChatTextSelectionOwner = new ChatTextSelectionOwner();
  aboutToAppear(): void { this.prepare(); this.prepareDiff(); }
  aboutToDisappear(): void { this.selections.dispose(); }
  private resetPosition(): void { this.selections.dispose(); this.horizontal.scrollTo({ xOffset: 0, yOffset: 0 }); this.vertical.scrollTo({ xOffset: 0, yOffset: 0 }); }
  private prepare(): void {
    const rows: CodeRow[] = []; let runs: MarkdownHighlight[] = [];
    highlightCode(this.text.replace(/\r\n/g, '\n'), this.language).forEach((run: MarkdownHighlight) => {
      const parts = run.text.split('\n');
      parts.forEach((part: string, index: number) => {
        if (part) runs.push({ text: part.replace(/\t/g, '    '), kind: run.kind });
        if (index < parts.length - 1) { rows.push({ number: String(rows.length + 1), runs }); runs = []; }
      });
    });
    rows.push({ number: String(rows.length + 1), runs }); this.rows.replace(rows);
    this.contentWidth = Math.max(240, ...this.text.split('\n').map((line: string) => this.lineWidth(line))) + 70;
  }
  private lineWidth(line: string): number {
    let width = 0;
    for (let i = 0; i < line.length; i++) width += line[i] === '\t' ? 32 : line.charCodeAt(i) > 255 ? 14 : 8;
    return width;
  }
  private prepareDiff(): void {
    this.diffRows.replace(this.lines);
    let width = 240;
    this.lines.forEach((line: DiffLine) => { width = Math.max(width, this.lineWidth(line.text) + 94); });
    this.diffContentWidth = width;
  }
  private color(kind: string): ResourceColor {
    if (kind === 'keyword') return $r('app.color.syntax_keyword');
    if (kind === 'string' || kind === 'add') return $r('app.color.syntax_string');
    if (kind === 'number') return $r('app.color.syntax_number');
    if (kind === 'comment' || kind === 'header') return $r('app.color.text_muted');
    if (kind === 'function') return $r('app.color.syntax_function');
    if (kind === 'type' || kind === 'hunk') return $r('app.color.syntax_type');
    if (kind === 'property') return $r('app.color.syntax_property');
    if (kind === 'delete') return $r('app.color.error_color');
    return $r('app.color.text_primary');
  }
  private async copy(): Promise<void> {
    try {
      const text = this.diffMode ? this.lines.map((line: DiffLine) => line.text).join('\n') : this.text;
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
      this.getUIContext().getPromptAction().showToast({ message: this.localized($r('app.string.workspace_preview_copied')) });
    } catch (_) { this.getUIContext().getPromptAction().showToast({ message: this.localized($r('app.string.workspace_copy_failed')) }); }
  }
  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Scroll(this.horizontal) {
        List({ scroller: this.vertical, space: 0 }) {
          if (this.diffMode) {
            LazyForEach(this.diffRows, (line: DiffLine, index: number) => {
              ListItem() {
                Column() {
                  Button({ type: ButtonType.Normal, stateEffect: this.canQuote }) {
                    Row({ space: 0 }) {
                      Text(line.oldLine).width(36).fontSize(10).fontColor($r('app.color.text_muted')).textAlign(TextAlign.End).margin({ right: 4 })
                  Text(line.newLine).width(36).fontSize(10).fontColor($r('app.color.text_muted')).textAlign(TextAlign.End).margin({ right: 8 })
                  Text(line.text.replace(/\r$/, '').replace(/\t/g, '    ') || ' ').fontSize(12).fontFamily('monospace').lineHeight(21)
                    .fontColor(this.color(line.kind)).layoutWeight(1)
                    }.width('100%').alignItems(VerticalAlign.Center)
                  }.width('100%').constraintSize({ minHeight: this.canQuote && (line.newLine || line.oldLine) ? M.touchSize : 21 })
                    .padding(0).borderRadius(0).id('diff-line-' + index)
                    .backgroundColor(this.selected === index ? $r('app.color.selected_background') :
                      line.kind === 'add' ? '#1275AA70' : line.kind === 'delete' ? '#12DD6575' : Color.Transparent)
                    .onClick(() => { if (this.canQuote && (line.newLine || line.oldLine)) this.onSelect(index); })
                  if (this.canQuote && this.selected === index) {
                    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
                      FormAction({ label: this.localized($r('app.string.wb_cite')), icon: 'chat', quiet: true,
                        actionId: 'diff-quote-main', onAction: () => this.onQuote(false) })
                      FormAction({ label: this.localized($r('app.string.wb_ask_side')), quiet: true,
                        actionId: 'diff-quote-side', onAction: () => this.onQuote(true) })
                    }.width(this.viewportWidth).backgroundColor($r('app.color.component_inset'))
                  }
                }.width('100%').alignItems(HorizontalAlign.Start)
              }
            }, (line: DiffLine, index: number) => index + ':' + JSON.stringify(line))
          } else {
            LazyForEach(this.rows, (row: CodeRow) => {
              ListItem() {
                Row({ space: 8 }) {
                  Text(row.number).width(38).fontSize(10).fontColor($r('app.color.text_muted')).textAlign(TextAlign.End)
                  Text(undefined, { controller: this.selections.controller(row.number) }) {
                    ForEach(row.runs, (run: MarkdownHighlight) => { Span(run.text).fontColor(this.color(run.kind)) })
                    if (row.runs.length === 0) Span(' ')
                  }.fontSize(12).fontFamily('monospace').lineHeight(21).layoutWeight(1).copyOption(CopyOptions.LocalDevice)
                  .attributeModifier(localSelectionCopy)
                    .onTextSelectionChange((start: number, end: number) => this.selections.changed(row.number, start, end))
                    .onDisAppear(() => this.selections.release(row.number))
                }.width('100%').constraintSize({ minHeight: 21 }).alignItems(VerticalAlign.Top)
              }
            }, (row: CodeRow) => row.number + ':' + JSON.stringify(row.runs))
          }
        }.width(this.diffMode ? Math.max(this.viewportWidth, this.diffContentWidth) : Math.max(this.viewportWidth, this.contentWidth)).height('100%')
          .scrollBar(BarState.Auto).scrollBarWidth(2).edgeEffect(EdgeEffect.None).padding({ top: 4, bottom: 4 })
      }.scrollable(ScrollDirection.Horizontal).width('100%').height('100%').scrollBar(BarState.Auto).scrollBarWidth(2)
      IconButton({ icon: 'copy', label: this.localized($r('app.string.workspace_copy_preview')), iconSize: M.iconInline, filled: true,
        onAction: (): void => { this.copy(); } })
    }.width('100%').height('100%').clip(true).backgroundColor($r('app.color.app_background'))
      .onSizeChange((_old: SizeOptions, size: SizeOptions) => { this.viewportWidth = Number(size.width) || 300; })
  }
}
