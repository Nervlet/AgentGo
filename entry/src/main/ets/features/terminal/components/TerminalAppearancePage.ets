import {
  TerminalPreferences, TerminalFontChoice, TerminalFontId, TERMINAL_FONT_CHOICES,
  MIN_TERMINAL_FONT_SIZE, MAX_TERMINAL_FONT_SIZE, defaultTerminalPreferences,
  terminalFontChoice, resizeTerminalFont
} from '../model/TerminalPreferences';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';

@Component
export struct TerminalAppearancePage {
  @Prop preferences: TerminalPreferences = defaultTerminalPreferences();
  @Prop viewportWidth: number = 700;
  @Prop rootBackVisible: boolean = true;
  onChange: (value: TerminalPreferences) => void = (_value: TerminalPreferences): void => {};
  onClose: () => void = (): void => {};

  @State private previewFonts: string[] = [];
  @State private error: string = '';

  aboutToAppear(): void {
    // Register each weight under its own family: FontOptions has no weight descriptor.
    const fonts = this.getUIContext().getFont();
    try {
      fonts.registerFont({ familyName: 'NervletJetBrainsMonoPreview', familySrc: $rawfile('terminal/fonts/JetBrainsMonoNerdFontMono-Regular.ttf') });
      fonts.registerFont({ familyName: 'NervletJetBrainsMonoBoldPreview', familySrc: $rawfile('terminal/fonts/JetBrainsMonoNerdFontMono-Bold.ttf') });
      this.previewFonts = this.previewFonts.concat(['jetbrains-mono']);
    } catch (_) {}
    try {
      fonts.registerFont({ familyName: 'NervletFiraCodePreview', familySrc: $rawfile('terminal/fonts/FiraCodeNerdFontMono-Regular.ttf') });
      fonts.registerFont({ familyName: 'NervletFiraCodeBoldPreview', familySrc: $rawfile('terminal/fonts/FiraCodeNerdFontMono-Bold.ttf') });
      this.previewFonts = this.previewFonts.concat(['fira-code']);
    } catch (_) {}
    try {
      fonts.registerFont({ familyName: 'NervletHackPreview', familySrc: $rawfile('terminal/fonts/HackNerdFontMono-Regular.ttf') });
      fonts.registerFont({ familyName: 'NervletHackBoldPreview', familySrc: $rawfile('terminal/fonts/HackNerdFontMono-Bold.ttf') });
      this.previewFonts = this.previewFonts.concat(['hack']);
    } catch (_) {}
  }

  private splitPreview(): boolean { return this.viewportWidth >= 680; }
  private previewAvailable(): boolean {
    return this.preferences.fontId === 'system-mono' || this.previewFonts.indexOf(this.preferences.fontId) >= 0;
  }
  private previewFamily(bold: boolean = false): string {
    if (!this.previewAvailable()) return 'Noto Sans Mono';
    const choice = terminalFontChoice(this.preferences.fontId);
    return bold ? choice.previewBoldFamily : choice.previewFamily;
  }
  private change(value: TerminalPreferences): void {
    this.error = '';
    try { this.onChange(value); }
    catch (_) { this.error = '外观设置未能保存，请重试'; }
  }
  private selectFont(id: TerminalFontId): void {
    if (id !== this.preferences.fontId) this.change({ fontId: id, fontSize: this.preferences.fontSize });
  }

  @Builder private fontOption(choice: TerminalFontChoice) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 8 }) {
        Column({ space: 3 }) {
          Text(choice.label).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text(choice.description).fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(1)
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (choice.id === this.preferences.fontId) {
          WorkbenchIcon({ name: 'check', iconSize: 18 })
        }
      }.width('100%').padding({ left: 12, right: 12, top: 9, bottom: 9 })
    }.id('terminal-font-' + choice.id).width('100%').constraintSize({ minHeight: 56 }).padding(0).borderRadius(8)
      .backgroundColor(choice.id === this.preferences.fontId ? $r('app.color.raised_background') : Color.Transparent)
      .accessibilityText(choice.label + (choice.id === this.preferences.fontId ? '，已选中' : ''))
      .onClick(() => this.selectFont(choice.id))
  }

  @Builder private preferencesControls() {
    Column({ space: 10 }) {
      Text('字体').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
      Column({ space: 2 }) {
        ForEach(TERMINAL_FONT_CHOICES, (choice: TerminalFontChoice) => { this.fontOption(choice) }, (choice: TerminalFontChoice) => choice.id)
      }.width('100%')
      Row() {
        Text('字号').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'minus', iconSize: 20, color: $r('app.color.text_primary') }) }.id('terminal-font-size-decrease').width(44).height(44).padding(0).fontSize(22)
          .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).borderRadius(8)
          .enabled(this.preferences.fontSize > MIN_TERMINAL_FONT_SIZE).accessibilityText('减小终端字号')
          .onClick(() => this.change(resizeTerminalFont(this.preferences, -1)))
        Text(this.preferences.fontSize.toString()).id('terminal-font-size').width(44).textAlign(TextAlign.Center).fontSize(15)
          .fontColor($r('app.color.text_primary')).accessibilityText('终端字号 ' + this.preferences.fontSize)
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'plus', iconSize: 20, color: $r('app.color.text_primary') }) }.id('terminal-font-size-increase').width(44).height(44).padding(0).fontSize(22)
          .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).borderRadius(8)
          .enabled(this.preferences.fontSize < MAX_TERMINAL_FONT_SIZE).accessibilityText('增大终端字号')
          .onClick(() => this.change(resizeTerminalFont(this.preferences, 1)))
      }.width('100%')
      Text('选择后立即应用到终端，并自动保存。').fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
      Button({ type: ButtonType.Normal }) {
        ActionLabel({ label: '恢复默认', icon: 'refresh', color: $r('app.color.text_secondary') })
      }.id('terminal-appearance-reset').height(44).fontSize(13).padding({ left: 10, right: 10 })
        .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
        .enabled(this.preferences.fontId !== 'jetbrains-mono' || this.preferences.fontSize !== 14)
        .onClick(() => this.change(defaultTerminalPreferences()))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder private fontPreview() {
    Column({ space: 10 }) {
      Row() {
        Text('预览').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Text(terminalFontChoice(this.preferences.fontId).label).fontSize(11).fontColor($r('app.color.text_muted'))
      }.width('100%')
      Scroll() {
        Column({ space: 8 }) {
          Text('$ nvim src/main.ts').fontFamily(this.previewFamily(true)).fontWeight(FontWeight.Bold)
            .fontSize(this.preferences.fontSize).fontColor($r('app.color.text_primary')).maxLines(1)
          Text('const ready = true;').fontFamily(this.previewFamily()).fontWeight(FontWeight.Normal)
            .fontSize(this.preferences.fontSize).fontColor($r('app.color.success_color')).maxLines(1)
          Text('0O  1lI  {} [] ()  => !=').fontFamily(this.previewFamily()).fontWeight(FontWeight.Normal)
            .fontSize(this.preferences.fontSize).fontColor($r('app.color.text_primary')).maxLines(1)
          Text('0123456789  abcdefghij').fontFamily(this.previewFamily()).fontWeight(FontWeight.Normal)
            .fontSize(this.preferences.fontSize).fontColor($r('app.color.text_primary')).maxLines(1)
          if (this.preferences.fontId !== 'system-mono' && this.previewAvailable()) {
            Text('\uf07c src  \uf121 main.ts  \ue0a0 main').id('terminal-font-preview-icons').fontFamily(this.previewFamily())
              .fontWeight(FontWeight.Normal).fontSize(this.preferences.fontSize).fontColor($r('app.color.text_secondary')).maxLines(1)
          }
          Text('终端中文 · Terminal').fontFamily(this.previewFamily()).fontWeight(FontWeight.Normal)
            .fontSize(this.preferences.fontSize).fontColor($r('app.color.text_secondary')).maxLines(1)
        }.padding(14).alignItems(HorizontalAlign.Start)
      }.id('terminal-font-preview').width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        .backgroundColor($r('app.color.panel_background')).borderRadius(8).align(Alignment.TopStart)
      if (!this.previewAvailable()) {
        Text('预览字体暂未加载，当前以系统等宽字体展示。').fontSize(11).lineHeight(18).fontColor($r('app.color.warning_color'))
      } else if (this.preferences.fontId === 'system-mono') {
        Text('系统等宽字体不包含 Nerd 图标，部分终端图标可能显示为方框。').fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
      } else {
        Text('内置 Mono 版本，包含终端常用图标。中文使用系统字体补充。').fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      Row() {
        if (this.rootBackVisible) {
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
            .id('terminal-appearance-back').width(44).height(44).padding(0).backgroundColor(Color.Transparent).onClick(() => this.onClose())
        }
        Text('终端外观').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          .layoutWeight(1).padding({ left: this.rootBackVisible ? 0 : 16 })
      }.height(44).width('100%').border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
      Scroll() {
        Column({ space: 12 }) {
          if (this.splitPreview()) {
            Row({ space: 24 }) {
              Column() { this.preferencesControls() }.width(250)
              Column() { this.fontPreview() }.layoutWeight(1)
            }.width('100%').alignItems(VerticalAlign.Top)
          } else {
            this.preferencesControls()
            this.fontPreview()
          }
          if (this.error) Text(this.error).fontSize(12).lineHeight(19).fontColor($r('app.color.error_color'))
        }.width('100%').constraintSize({ maxWidth: 940 }).padding(16).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('terminal-appearance-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
