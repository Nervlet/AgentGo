import { highlightCode, SyntaxKind, SyntaxToken } from '../model/SyntaxHighlight';

@Component
export struct CodePreviewPane {
  @Prop @Watch('refreshCode') path: string = '';
  @Prop @Watch('refreshCode') source: string = '';
  @Prop notice: string = '只读';
  @State private tokens: SyntaxToken[] = [];
  @State private language: string = '纯文本';
  @State private lineCount: number = 1;
  @State private numbers: string = '1';
  private verticalScroller: Scroller = new Scroller();
  private horizontalScroller: Scroller = new Scroller();
  private renderedPath: string = '';
  private renderedSource: string = '';

  aboutToAppear(): void { this.refreshCode(); }

  private refreshCode(): void {
    if (this.renderedPath === this.path && this.renderedSource === this.source && this.tokens.length > 0) return;
    this.renderedPath = this.path; this.renderedSource = this.source;
    const code = highlightCode(this.path, this.source);
    this.tokens = code.tokens; this.language = code.language; this.lineCount = code.lineCount;
    const numbers: string[] = [];
    for (let line = 1; line <= code.lineCount; line += 1) numbers.push(line.toString());
    this.numbers = numbers.join('\n');
    setTimeout((): void => {
      this.verticalScroller.scrollTo({ xOffset: 0, yOffset: 0 });
      this.horizontalScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    }, 0);
  }

  private tokenColor(kind: SyntaxKind): ResourceColor {
    if (kind === 'keyword') return $r('app.color.syntax_keyword');
    if (kind === 'string') return $r('app.color.syntax_string');
    if (kind === 'number') return $r('app.color.syntax_number');
    if (kind === 'comment') return $r('app.color.syntax_comment');
    if (kind === 'function') return $r('app.color.syntax_function');
    if (kind === 'type') return $r('app.color.syntax_type');
    if (kind === 'property') return $r('app.color.syntax_property');
    if (kind === 'heading' || kind === 'markup') return $r('app.color.syntax_keyword');
    if (kind === 'link') return $r('app.color.syntax_property');
    return $r('app.color.text_primary');
  }

  build() {
    Column() {
      Scroll(this.verticalScroller) {
        Row() {
          Text(this.numbers).id('code-line-numbers').fontFamily('monospace').fontSize(12).lineHeight(20)
            .fontColor($r('app.color.syntax_comment')).textAlign(TextAlign.End)
            .width(Math.max(34, this.lineCount.toString().length * 8 + 16))
            .padding({ left: 6, right: 8, top: 10, bottom: 10 })
            .backgroundColor($r('app.color.app_background')).accessibilityLevel('no')
          Scroll(this.horizontalScroller) {
            Text() {
              ForEach(this.tokens, (token: SyntaxToken) => {
                Span(token.text).fontColor(this.tokenColor(token.kind))
              }, (_token: SyntaxToken, index: number) => index.toString())
            }.id('code-source').fontFamily('monospace').fontSize(12).lineHeight(20)
              .fontColor($r('app.color.text_primary')).copyOption(CopyOptions.InApp)
              .padding({ left: 10, right: 16, top: 10, bottom: 10 })
          }.id('code-horizontal-scroll').layoutWeight(1).height(this.lineCount * 20 + 20)
            .scrollable(ScrollDirection.Horizontal).align(Alignment.TopStart)
            .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.None)
        }.width('100%').alignItems(VerticalAlign.Top)
      }.id('code-vertical-scroll').layoutWeight(1).width('100%').align(Alignment.TopStart)
        .scrollBar(BarState.Auto).edgeEffect(EdgeEffect.None)
      Row({ space: 8 }) {
        Text(this.language + ' · ' + this.lineCount + ' 行').fontSize(10)
          .fontColor($r('app.color.text_muted')).layoutWeight(1)
        Text(this.notice).fontSize(10).fontColor($r('app.color.text_muted'))
      }.width('100%').height(28).padding({ left: 10, right: 10 })
        .border({ width: { top: 0.5 }, color: $r('app.color.divider_color') })
    }.width('100%').height('100%').backgroundColor($r('app.color.panel_background')).clip(true)
  }
}
