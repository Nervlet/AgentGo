import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { SettingsSection } from '../../settings/components/SettingsSection';
import {
  TerminalPreferences, TerminalFontChoice, TerminalFontId, TERMINAL_FONT_CHOICES,
  MIN_TERMINAL_FONT_SIZE, MAX_TERMINAL_FONT_SIZE, defaultTerminalPreferences,
  terminalFontChoice
} from '../../../core/settings/TerminalPreferences';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { AppAppearance, AppTheme, AppAccent, defaultAppAppearance, appAccentColor, MIN_APP_FONT_SIZE, MAX_APP_FONT_SIZE } from '../../../core/settings/AppAppearance';
import { ApplicationConfiguration } from '../../../core/application/ApplicationConfiguration';
import { MIN_APP_ZOOM, MAX_APP_ZOOM, APP_ZOOM_STEP } from '../../../core/settings/AppZoom';
import { SettingsHeader } from '../../settings/components/SettingsHeader';
import { ActionLabel } from '../../../shared/components/ActionLabel';

@Component
export struct TerminalAppearancePage {
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  @Prop preferences: TerminalPreferences = defaultTerminalPreferences();
  @Prop viewportWidth: number = 700;
  @Prop rootBackVisible: boolean = true;
  onClose: () => void = (): void => {};

  @StorageProp('appAppearance') private appearance: AppAppearance = defaultAppAppearance();
  @StorageProp('appZoomPercent') private zoomPercent: number = 100;
  @StorageProp('appZoomAvailable') private zoomAvailable: boolean = false;
  @StorageProp('appZoomError') private zoomRuntimeError: string = '';
  @State private zoomError: string = '';
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentBackground') private accentBackground: string = '#E9EEFC';
  @StorageProp('isDarkMode') private dark: boolean = false;
  @StorageProp('workbenchForeground') @Watch('foregroundChanged') private foreground: boolean = true;
  private pendingTerminal?: TerminalPreferences;
  @State private previewFonts: string[] = [];
  @State private error: string = '';

  aboutToAppear(): void {
    this.appearance = ApplicationConfiguration.manager().appearance();
    this.error = AppStorage.get<string>('appAppearanceError') ?? '';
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

  aboutToDisappear(): void { this.flush(); }
  private foregroundChanged(): void { if (!this.foreground) this.flush(); }
  private flush(): void {
    try { ApplicationConfiguration.manager().commitAppearancePreview(); } catch (_) { this.error = '界面字号未能保存，请重试'; }
    this.appearance = ApplicationConfiguration.manager().appearance();
    if (this.pendingTerminal) { const value = this.pendingTerminal; this.pendingTerminal = undefined; this.change(value); }
  }
  private changeAppearance(theme: AppTheme, accent: AppAccent, size: number, commit: boolean = true): void {
    const next: AppAppearance = { theme, accent, fontSize: Math.round(size) };
    this.error = '';
    try {
      ApplicationConfiguration.manager().setAppearance(next, !commit);
      this.appearance = ApplicationConfiguration.manager().appearance();
    } catch (_) { this.error = 'App 外观未能保存，请重试'; }
  }
  private resizeTerminal(value: number, mode: SliderChangeMode): void {
    const next: TerminalPreferences = { fontId: this.preferences.fontId, fontSize: Math.round(value) };
    this.pendingTerminal = next;
    try { ApplicationConfiguration.manager().setTerminal(next, true); }
    catch (_) { this.error = '终端外观暂时无法预览，请重试'; }
    if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) this.flush();
  }
  private changeZoom(percent: number): void {
    this.zoomError = '';
    try { ApplicationConfiguration.manager().setZoom(percent); }
    catch (error) { this.zoomError = (error as Error).message + '。可重试保存当前比例。'; }
  }
  private previewAvailable(): boolean {
    return this.preferences.fontId === 'system-mono' || this.previewFonts.indexOf(this.preferences.fontId) >= 0;
  }
  private previewFamily(bold: boolean = false): string {
    if (!this.previewAvailable()) return 'Noto Sans Mono';
    const choice = terminalFontChoice(this.preferences.fontId);
    return bold ? choice.previewBoldFamily : choice.previewFamily;
  }
  private change(value: TerminalPreferences): void {
    this.pendingTerminal = undefined;
    this.error = '';
    try { ApplicationConfiguration.manager().setTerminal(value); }
    catch (_) {
      this.error = '外观设置未能保存，请重试';
      try { ApplicationConfiguration.manager().setTerminal(ApplicationConfiguration.manager().settings().terminal, true); } catch (_) {}
    }
  }
  private selectFont(id: TerminalFontId): void {
    if (id !== this.preferences.fontId) this.change({ fontId: id, fontSize: this.preferences.fontSize });
  }

  private fontOptions(): SelectOption[] {
    return TERMINAL_FONT_CHOICES.map((choice: TerminalFontChoice): SelectOption => ({ value: choice.label }));
  }

  @Builder private preferencesControls() {
    Column({ space: 10 }) {
      Text('终端使用独立深色配色，不随 App 主题切换。').fontSize(12).fontColor($r('app.color.text_secondary'))
      Text('字体').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
      Select(this.fontOptions()).id('terminal-font-select').width('100%').height(44).borderRadius(8)
        .selected(TERMINAL_FONT_CHOICES.findIndex((choice: TerminalFontChoice) => choice.id === this.preferences.fontId))
        .value(terminalFontChoice(this.preferences.fontId).label).font({ size: 14 }).fontColor($r('app.color.text_primary'))
        .backgroundColor($r('app.color.raised_background')).accessibilityText('终端字体')
        .onSelect((index: number) => { if (index >= 0 && index < TERMINAL_FONT_CHOICES.length) this.selectFont(TERMINAL_FONT_CHOICES[index].id); })
      Row() {
        Text('终端文字大小').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(this.preferences.fontSize.toString()).id('terminal-font-size').fontSize(13).fontColor(this.accent)
      }.width('100%')
      Slider({ value: this.preferences.fontSize, min: MIN_TERMINAL_FONT_SIZE, max: MAX_TERMINAL_FONT_SIZE, step: 1 })
        .id('terminal-font-size-slider').width('100%').height(44).selectedColor(this.accent).blockColor(this.accent)
        .trackColor($r('app.color.selected_background')).accessibilityText('终端文字大小，' + MIN_TERMINAL_FONT_SIZE + ' 到 ' + MAX_TERMINAL_FONT_SIZE)
        .onChange((value: number, mode: SliderChangeMode) => this.resizeTerminal(value, mode))
      Row() {
        Text(MIN_TERMINAL_FONT_SIZE.toString()).fontSize(11).fontColor($r('app.color.text_muted'))
        Blank()
        Text(MAX_TERMINAL_FONT_SIZE.toString()).fontSize(11).fontColor($r('app.color.text_muted'))
      }.width('100%')
      Text('也可在终端内双指捏合或张开调整字号，松手自动保存。').fontSize(12).fontColor($r('app.color.text_secondary'))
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
            .fontSize(this.preferences.fontSize + 'vp').fontColor($r('app.color.terminal_foreground')).maxLines(1)
          Text('const ready = true;').fontFamily(this.previewFamily()).fontWeight(FontWeight.Normal)
            .fontSize(this.preferences.fontSize + 'vp').fontColor($r('app.color.terminal_success')).maxLines(1)
          Text('0O  1lI  {} [] ()  => !=').fontFamily(this.previewFamily()).fontWeight(FontWeight.Normal)
            .fontSize(this.preferences.fontSize + 'vp').fontColor($r('app.color.terminal_foreground')).maxLines(1)
          Text('0123456789  abcdefghij').fontFamily(this.previewFamily()).fontWeight(FontWeight.Normal)
            .fontSize(this.preferences.fontSize + 'vp').fontColor($r('app.color.terminal_foreground')).maxLines(1)
          if (this.preferences.fontId !== 'system-mono' && this.previewAvailable()) {
            Text('\uf07c src  \uf121 main.ts  \ue0a0 main').id('terminal-font-preview-icons').fontFamily(this.previewFamily())
              .fontWeight(FontWeight.Normal).fontSize(this.preferences.fontSize + 'vp').fontColor($r('app.color.terminal_secondary')).maxLines(1)
          }
          Text('终端中文 · Terminal').fontFamily(this.previewFamily()).fontWeight(FontWeight.Normal)
            .fontSize(this.preferences.fontSize + 'vp').fontColor($r('app.color.terminal_secondary')).maxLines(1)
        }.padding(14).alignItems(HorizontalAlign.Start)
      }.id('terminal-font-preview').width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        .backgroundColor($r('app.color.terminal_background')).borderRadius(8).align(Alignment.TopStart)
      if (!this.previewAvailable()) {
        Text('预览字体暂未加载，当前以系统等宽字体展示。').fontSize(11).lineHeight(18).fontColor($r('app.color.warning_color'))
      } else if (this.preferences.fontId === 'system-mono') {
        Text('系统等宽字体不包含 Nerd 图标，部分终端图标可能显示为方框。').fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
      } else {
        Text('内置 Mono 版本，包含终端常用图标。中文使用系统字体补充。').fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder private themePreview(theme: AppTheme) {
    Row() {
      Column({ space: 7 }) {
        Rect().width('64%').height(4).fill(this.accent).borderRadius(2)
        Rect().width('64%').height(3).fill(theme === 'dark' ? $r('app.color.settings_preview_dark_line') : $r('app.color.settings_preview_light_line')).borderRadius(2)
      }.width('30%').height(64).padding({ top: 12 }).alignItems(HorizontalAlign.Center)
      Column({ space: 7 }) {
        Rect().width('56%').height(5).fill(theme === 'dark' || theme === 'system' ? $r('app.color.settings_preview_light') : $r('app.color.settings_preview_dark')).borderRadius(2)
        Rect().width('88%').height(3).fill(theme === 'dark' || theme === 'system' ? $r('app.color.settings_preview_dark_line') : $r('app.color.settings_preview_light_line')).borderRadius(2)
        Rect().width('88%').height(3).fill(theme === 'dark' || theme === 'system' ? $r('app.color.settings_preview_dark_line') : $r('app.color.settings_preview_light_line')).borderRadius(2)
      }.layoutWeight(1).height(64).padding({ top: 12, left: 8 }).alignItems(HorizontalAlign.Start)
        .backgroundColor(theme === 'system' || theme === 'dark' ? $r('app.color.settings_preview_dark') : $r('app.color.settings_preview_light'))
    }.width('100%').height(64).clip(true).borderRadius(ComponentMetrics.chipRadius)
      .backgroundColor(theme === 'dark' ? $r('app.color.settings_preview_dark') : $r('app.color.settings_preview_light'))
      .accessibilityLevel('no-hide-descendants')
  }
  @Builder private themeOption(theme: AppTheme, title: string) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: ComponentMetrics.spaceSm }) {
        this.themePreview(theme)
        Row({ space: ComponentMetrics.spaceXs }) {
          Text(title).fontSize(ComponentMetrics.typeCaption).maxLines(2).fontColor($r('app.color.text_primary'))
          if (this.appearance.theme === theme) WorkbenchIcon({ name: 'check', iconSize: ComponentMetrics.iconInline, color: this.accent })
        }.constraintSize({ minHeight: 24 }).justifyContent(FlexAlign.Center)
      }.width('100%').padding(ComponentMetrics.spaceSm)
    }.id('app-theme-' + theme).layoutWeight(1).padding(0).borderRadius(ComponentMetrics.controlRadius)
      .border({ width: 1, color: this.appearance.theme === theme ? this.accent : $r('app.color.settings_divider') })
      .backgroundColor(this.appearance.theme === theme ? this.accentBackground : Color.Transparent)
      .accessibilityText(title + (this.appearance.theme === theme ? '，已选中' : ''))
      .onClick(() => this.changeAppearance(theme, this.appearance.accent, this.appearance.fontSize))
  }
  @Builder private accentOption(accent: AppAccent, label: string) {
    Button({ type: ButtonType.Normal }) {
      Stack() {
        Circle().width(24).height(24).fill(appAccentColor(accent, this.dark))
        if (this.appearance.accent === accent) WorkbenchIcon({ name: 'check', iconSize: 16, color: this.accentContent })
      }
    }.id('app-accent-' + accent).width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).padding(0)
      .backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius)
      .accessibilityText(label + (this.appearance.accent === accent ? '，已选中' : ''))
      .onClick(() => this.changeAppearance(this.appearance.theme, accent, this.appearance.fontSize))
  }
  @Builder private appControls() {
    Column({ space: 16 }) {
      Text('配色').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
      Row({ space: 8 }) {
        this.themeOption('system', '跟随系统')
        this.themeOption('light', '浅色')
        this.themeOption('dark', '深色')
      }.width('100%')
      Row() {
        Text('强调色').fontSize(ComponentMetrics.typeLabel).fontColor($r('app.color.text_primary')).layoutWeight(1)
        this.accentOption('violet', '紫色'); this.accentOption('blue', '蓝色'); this.accentOption('green', '绿色')
      }.width('100%').padding({ top: ComponentMetrics.spaceMd })
    }.width('100%').padding({ bottom: ComponentMetrics.spaceLg }).alignItems(HorizontalAlign.Start)
      .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
    this.zoomControls()
    Column({ space: 8 }) {
      Row() {
        Text('界面文字大小').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(this.appearance.fontSize.toString()).fontSize(13).fontColor(this.accent)
      }.width('100%')
      Text('单独调整文字，不改变控件大小。').fontSize(12).fontColor($r('app.color.text_secondary'))
      Slider({ value: this.appearance.fontSize, min: MIN_APP_FONT_SIZE, max: MAX_APP_FONT_SIZE, step: 1 }).id('app-font-size-slider')
        .width('100%').height(44).selectedColor(this.accent).blockColor(this.accent).trackColor($r('app.color.selected_background'))
        .accessibilityText('界面文字大小，' + MIN_APP_FONT_SIZE + ' 到 ' + MAX_APP_FONT_SIZE)
        .onChange((value: number, mode: SliderChangeMode) => {
          this.changeAppearance(this.appearance.theme, this.appearance.accent, value, false);
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) this.flush();
        })
      Row() { Text(MIN_APP_FONT_SIZE.toString()).fontSize(11).fontColor($r('app.color.text_muted')); Blank(); Text(MAX_APP_FONT_SIZE.toString()).fontSize(11).fontColor($r('app.color.text_muted')) }.width('100%')
      Button('恢复默认字号', { type: ButtonType.Normal }).id('app-font-size-reset').height(44)
        .fontSize(13).fontColor($r('app.color.text_secondary')).backgroundColor(Color.Transparent)
        .enabled(this.appearance.fontSize !== 14)
        .onClick(() => this.changeAppearance(this.appearance.theme, this.appearance.accent, 14))
    }.width('100%').padding({ bottom: ComponentMetrics.spaceLg }).alignItems(HorizontalAlign.Start)
      .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
  }
  @Builder private zoomControls() {
    Column({ space: 8 }) {
      Text('界面缩放').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text('主界面可用双指缩放；终端内手势仅调整终端字号。')
        .fontSize(12).fontColor($r('app.color.text_secondary'))
      Row({ space: 12 }) {
        Button('−', { type: ButtonType.Normal }).id('app-zoom-out').width(44).height(44)
          .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary')).borderRadius(ComponentMetrics.controlRadius)
          .accessibilityText('缩小界面').enabled(this.zoomAvailable && this.zoomPercent > MIN_APP_ZOOM)
          .onClick(() => this.changeZoom(this.zoomPercent - APP_ZOOM_STEP))
        Text(this.zoomPercent + '%').id('app-zoom-percent').fontSize(17).fontColor(this.accent)
          .textAlign(TextAlign.Center).layoutWeight(1).accessibilityText('界面缩放 ' + this.zoomPercent + '%')
        Button('+', { type: ButtonType.Normal }).id('app-zoom-in').width(44).height(44)
          .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary')).borderRadius(ComponentMetrics.controlRadius)
          .accessibilityText('放大界面').enabled(this.zoomAvailable && this.zoomPercent < MAX_APP_ZOOM)
          .onClick(() => this.changeZoom(this.zoomPercent + APP_ZOOM_STEP))
      }.width('100%')
      Button('恢复 100%', { type: ButtonType.Normal }).id('app-zoom-reset').height(44)
        .fontSize(13).fontColor($r('app.color.text_secondary')).backgroundColor(Color.Transparent)
        .enabled(this.zoomAvailable && this.zoomPercent !== 100).onClick(() => this.changeZoom(100))
      if (!this.zoomAvailable) Text('当前系统或窗口暂不支持整体缩放。').fontSize(12).fontColor($r('app.color.text_secondary'))
      if (this.zoomError || this.zoomRuntimeError) {
        Text(this.zoomError || this.zoomRuntimeError).fontSize(12).fontColor($r('app.color.error_color'))
        Button('重试保存', { type: ButtonType.Normal }).height(44).enabled(this.zoomAvailable)
          .onClick(() => this.changeZoom(this.zoomPercent))
      }
    }.width('100%').padding({ bottom: ComponentMetrics.spaceLg }).alignItems(HorizontalAlign.Start)
      .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
  }
  @Builder private livePreview() {
    Column({ space: 18 }) {
      Column({ space: 6 }) {
        Text('AgentGo').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text('连接机器，开始你的下一项任务。').fontSize(13).lineHeight(20).fontColor($r('app.color.text_secondary'))
        Text('这段文字随界面字号实时调整。').fontSize(11).fontColor($r('app.color.text_muted'))
      }.width('100%').padding(14).borderRadius(10).backgroundColor($r('app.color.raised_background')).alignItems(HorizontalAlign.Start)
      this.fontPreview()
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Column() {
      SettingsHeader({ title: 'App 外观', backVisible: this.rootBackVisible, onBack: this.onClose })
      Scroll() {
        Column({ space: ComponentMetrics.spaceXl }) {
          this.appControls()
          SettingsSection({ title: '终端字体', body: () => { this.preferencesControls(); } })
          SettingsSection({ title: '实时预览', body: () => { this.livePreview(); } })
          if (this.error) Text(this.error).fontSize(12).lineHeight(19).fontColor($r('app.color.error_color'))
        }.width('100%').padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('terminal-appearance-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
