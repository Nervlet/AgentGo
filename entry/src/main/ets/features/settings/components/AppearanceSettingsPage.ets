import { SettingsSection } from './SettingsSection';
import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import {
  TerminalPreferences, TerminalFontChoice, TerminalFontId, terminalFontChoices,
  MIN_TERMINAL_FONT_SIZE, MAX_TERMINAL_FONT_SIZE, defaultTerminalPreferences,
  terminalFontChoice
} from '../../../core/settings/TerminalPreferences';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { AppAppearance, AppTheme, AppAccent, defaultAppAppearance, appAccentColor, MIN_APP_FONT_SIZE, MAX_APP_FONT_SIZE } from '../../../core/settings/AppAppearance';
import { ApplicationConfiguration } from '../../../core/application/ApplicationConfiguration';
import { MIN_APP_ZOOM, MAX_APP_ZOOM, APP_ZOOM_STEP } from '../../../core/settings/AppZoom';
import { PageHeader } from '../../../shared/components/PageHeader';
import { FormAction } from '../../../shared/components/FormAction';
import { IconButton } from '../../../shared/components/IconButton';
import { FormFeedback } from '../../../shared/components/FormFeedback';

@Component
export struct AppearanceSettingsPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  /** 'app' for App appearance, 'terminal' for terminal font and size. */
  @Prop section: string = 'app';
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
    try { ApplicationConfiguration.manager().commitAppearancePreview(); } catch (_) { this.error = this.localized($r('app.string.workspace_could_not_save_the_interface_font_size_try')); }
    this.appearance = ApplicationConfiguration.manager().appearance();
    if (this.pendingTerminal) { const value = this.pendingTerminal; this.pendingTerminal = undefined; this.change(value); }
  }
  private changeAppearance(theme: AppTheme, accent: AppAccent, size: number, commit: boolean = true): void {
    const next: AppAppearance = { theme, accent, fontSize: Math.round(size) };
    this.error = '';
    try {
      ApplicationConfiguration.manager().setAppearance(next, !commit);
      this.appearance = ApplicationConfiguration.manager().appearance();
    } catch (_) { this.error = this.localized($r('app.string.workspace_could_not_save_app_appearance_try_again')); }
  }
  private resizeTerminal(value: number, mode: SliderChangeMode): void {
    const next: TerminalPreferences = { fontId: this.preferences.fontId, fontSize: Math.round(value) };
    this.pendingTerminal = next;
    try { ApplicationConfiguration.manager().setTerminal(next, true); }
    catch (_) { this.error = this.localized($r('app.string.workspace_terminal_appearance_preview_is_temporarily_unavailable_try_again')); }
    if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) this.flush();
  }
  private changeZoom(percent: number): void {
    this.zoomError = '';
    try { ApplicationConfiguration.manager().setZoom(percent); }
    catch (error) { this.zoomError = this.localized($r('app.string.workspace_scale_save_error'), (error as Error).message); }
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
      this.error = this.localized($r('app.string.workspace_could_not_save_appearance_settings_try_again'));
      try { ApplicationConfiguration.manager().setTerminal(ApplicationConfiguration.manager().settings().terminal, true); } catch (_) {}
    }
  }
  private selectFont(id: TerminalFontId): void {
    if (id !== this.preferences.fontId) this.change({ fontId: id, fontSize: this.preferences.fontSize });
  }

  private fontOptions(): SelectOption[] {
    return terminalFontChoices().map((choice: TerminalFontChoice): SelectOption => ({ value: choice.label }));
  }

  @Builder private preferencesControls() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Select(this.fontOptions()).id('terminal-font-select').width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
        .borderRadius(ComponentMetrics.controlRadius)
        .selected(terminalFontChoices().findIndex((choice: TerminalFontChoice) => choice.id === this.preferences.fontId))
        .value(terminalFontChoice(this.preferences.fontId).label).font({ size: ComponentMetrics.typeBody }).fontColor($r('app.color.text_primary'))
        .backgroundColor($r('app.color.raised_background')).accessibilityText($r('app.string.workspace_terminal_font'))
        .onSelect((index: number) => { if (index >= 0 && index < terminalFontChoices().length) this.selectFont(terminalFontChoices()[index].id); })
      Row() {
        Text($r('app.string.workspace_terminal_text_size')).fontSize(ComponentMetrics.typeBody).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(this.preferences.fontSize.toString()).id('terminal-font-size').fontSize(ComponentMetrics.typeBody).fontColor(this.accent)
      }.width('100%')
      Slider({ value: this.preferences.fontSize, min: MIN_TERMINAL_FONT_SIZE, max: MAX_TERMINAL_FONT_SIZE, step: 1 })
        .id('terminal-font-size-slider').width('100%').height(ComponentMetrics.touchSize).selectedColor(this.accent).blockColor(this.accent)
        .trackColor($r('app.color.selected_background')).accessibilityText(this.localized($r('app.string.workspace_terminal_font_range'), MIN_TERMINAL_FONT_SIZE, MAX_TERMINAL_FONT_SIZE))
        .onChange((value: number, mode: SliderChangeMode) => this.resizeTerminal(value, mode))
      Row() {
        Text(MIN_TERMINAL_FONT_SIZE.toString()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
        Blank()
        Text(MAX_TERMINAL_FONT_SIZE.toString()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
      }.width('100%')
      FormAction({ actionId: 'terminal-appearance-reset', label: this.localized($r('app.string.workspace_reset_to_default')), icon: 'refresh', quiet: true,
        available: this.preferences.fontId !== 'jetbrains-mono' || this.preferences.fontSize !== 14,
        onAction: (): void => this.change(defaultTerminalPreferences()) })
    }.width('100%').padding({ top: ComponentMetrics.spaceMd, bottom: ComponentMetrics.spaceMd }).alignItems(HorizontalAlign.Start)
  }

  @Builder private fontPreview() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Row() {
        Text($r('app.string.workspace_preview')).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Text(terminalFontChoice(this.preferences.fontId).label).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
      }.width('100%')
      Scroll() {
        Column({ space: ComponentMetrics.spaceSm }) {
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
          Text($r('app.string.workspace_terminal')).fontFamily(this.previewFamily()).fontWeight(FontWeight.Normal)
            .fontSize(this.preferences.fontSize + 'vp').fontColor($r('app.color.terminal_secondary')).maxLines(1)
        }.padding(ComponentMetrics.surfaceInset).alignItems(HorizontalAlign.Start)
      }.id('terminal-font-preview').width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        .backgroundColor($r('app.color.terminal_background')).borderRadius(ComponentMetrics.controlRadius).align(Alignment.TopStart)
      if (!this.previewAvailable()) {
        Text($r('app.string.workspace_the_preview_font_is_not_loaded_yet_using')).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.warning_color'))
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
        }.constraintSize({ minHeight: ComponentMetrics.spaceXl }).justifyContent(FlexAlign.Center)
      }.width('100%').padding(ComponentMetrics.spaceSm)
    }.id('app-theme-' + theme).layoutWeight(1).padding(0)
      .border({ width: 1, color: this.appearance.theme === theme ? this.accent : $r('app.color.settings_divider'), radius: ComponentMetrics.controlRadius })
      .backgroundColor(this.appearance.theme === theme ? $r('app.color.settings_selected') : Color.Transparent)
      .accessibilityText(this.appearance.theme === theme ? this.localized($r('app.string.workspace_selected_label'), title) : title)
      .onClick(() => this.changeAppearance(theme, this.appearance.accent, this.appearance.fontSize))
  }
  @Builder private accentOption(accent: AppAccent, label: string) {
    Button({ type: ButtonType.Normal }) {
      Stack() {
        Circle().width(ComponentMetrics.spaceXl).height(ComponentMetrics.spaceXl).fill(appAccentColor(accent, this.dark))
        if (this.appearance.accent === accent) WorkbenchIcon({ name: 'check', iconSize: ComponentMetrics.iconInline, color: this.accentContent })
      }
    }.id('app-accent-' + accent).width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).padding(0)
      .backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius)
      .accessibilityText(this.appearance.accent === accent ? this.localized($r('app.string.workspace_selected_label'), label) : label)
      .onClick(() => this.changeAppearance(this.appearance.theme, accent, this.appearance.fontSize))
  }
  @Builder private appControls() {
    Column({ space: ComponentMetrics.spaceLg }) {
      Row({ space: ComponentMetrics.spaceSm }) {
        this.themeOption('system', this.localized($r('app.string.workspace_follow_system')))
        this.themeOption('light', this.localized($r('app.string.workspace_light')))
        this.themeOption('dark', this.localized($r('app.string.workspace_dark')))
      }.width('100%')
      Row() {
        Text($r('app.string.workspace_accent_color')).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
        this.accentOption('violet', this.localized($r('app.string.workspace_purple'))); this.accentOption('blue', this.localized($r('app.string.workspace_blue'))); this.accentOption('green', this.localized($r('app.string.workspace_green')))
      }.width('100%')
    }.width('100%').padding({ top: ComponentMetrics.spaceMd, bottom: ComponentMetrics.spaceMd }).alignItems(HorizontalAlign.Start)
  }
  private sizeIsDefault(): boolean { return this.appearance.fontSize === 14 && (!this.zoomAvailable || this.zoomPercent === 100); }
  private resetSize(): void {
    if (this.appearance.fontSize !== 14) this.changeAppearance(this.appearance.theme, this.appearance.accent, 14);
    if (this.zoomAvailable && this.zoomPercent !== 100) this.changeZoom(100);
  }
  /** Whole-interface scale and text size share one section and one reset. */
  @Builder private sizeControls() {
    Column({ space: ComponentMetrics.spaceSm }) {
      Row({ space: ComponentMetrics.spaceXs }) {
        Text($r('app.string.workspace_interface_scale')).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
        IconButton({ icon: 'minus', label: this.localized($r('app.string.workspace_zoom_out_interface')), buttonId: 'app-zoom-out', subtleHover: true,
          color: $r('app.color.text_primary'), available: this.zoomAvailable && this.zoomPercent > MIN_APP_ZOOM,
          onAction: (): void => this.changeZoom(this.zoomPercent - APP_ZOOM_STEP) })
        Text(this.zoomAvailable ? this.zoomPercent + '%' : '—').id('app-zoom-percent').fontSize(ComponentMetrics.typeBody).fontColor(this.accent)
          .textAlign(TextAlign.Center).constraintSize({ minWidth: ComponentMetrics.touchSize })
          .accessibilityText(this.localized($r('app.string.workspace_interface_scale_percent'), this.zoomPercent))
        IconButton({ icon: 'plus', label: this.localized($r('app.string.workspace_zoom_in_interface')), buttonId: 'app-zoom-in', subtleHover: true,
          color: $r('app.color.text_primary'), available: this.zoomAvailable && this.zoomPercent < MAX_APP_ZOOM,
          onAction: (): void => this.changeZoom(this.zoomPercent + APP_ZOOM_STEP) })
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
      if (!this.zoomAvailable) Text($r('app.string.workspace_interface_scaling_is_not_currently_supported_by_this')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
      if (this.zoomError || this.zoomRuntimeError) {
        FormFeedback({ message: this.zoomError || this.zoomRuntimeError, error: true })
        FormAction({ actionId: 'app-zoom-retry', label: this.localized($r('app.string.workspace_retry_save')), available: this.zoomAvailable,
          onAction: (): void => this.changeZoom(this.zoomPercent) })
      }
      Row() {
        Text($r('app.string.workspace_interface_text_size')).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(this.appearance.fontSize.toString()).fontSize(ComponentMetrics.typeBody).fontColor(this.accent)
      }.width('100%').padding({ top: ComponentMetrics.spaceSm })
      Slider({ value: this.appearance.fontSize, min: MIN_APP_FONT_SIZE, max: MAX_APP_FONT_SIZE, step: 1 }).id('app-font-size-slider')
        .width('100%').height(ComponentMetrics.touchSize).selectedColor(this.accent).blockColor(this.accent).trackColor($r('app.color.selected_background'))
        .accessibilityText(this.localized($r('app.string.workspace_interface_font_range'), MIN_APP_FONT_SIZE, MAX_APP_FONT_SIZE))
        .onChange((value: number, mode: SliderChangeMode) => {
          this.changeAppearance(this.appearance.theme, this.appearance.accent, value, false);
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) this.flush();
        })
      FormAction({ actionId: 'app-size-reset', label: this.localized($r('app.string.workspace_reset_to_default')), quiet: true,
        available: !this.sizeIsDefault(), onAction: (): void => this.resetSize() })
    }.width('100%').padding({ top: ComponentMetrics.spaceMd, bottom: ComponentMetrics.spaceMd }).alignItems(HorizontalAlign.Start)
  }
  @Builder private appPreview() {
    Column({ space: ComponentMetrics.spaceLg }) {
      Column({ space: ComponentMetrics.spaceXs }) {
        Text('AgentGo').fontSize(ComponentMetrics.typeHeading).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text($r('app.string.workspace_connect_to_a_host_and_start_your_next')).fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody).fontColor($r('app.color.text_secondary'))
      }.width('100%').padding(ComponentMetrics.surfaceInset).borderRadius(ComponentMetrics.controlRadius).backgroundColor($r('app.color.raised_background')).alignItems(HorizontalAlign.Start)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Column() {
      PageHeader({ settingsStyle: true,
        title: this.section === 'terminal' ? this.localized($r('app.string.settings_terminal')) : this.localized($r('app.string.workspace_app_appearance')), level: 2, backVisible: this.rootBackVisible,
        backLabel: this.localized($r('app.string.settings_settings_184')), onBack: this.onClose }).margin({ bottom: ComponentMetrics.spaceLg })
      Scroll() {
        Column() {
          if (this.section === 'terminal') {
            SettingsSection({ title: this.localized($r('app.string.workspace_font')), icon: 'terminal-square', grouped: true,
              body: () => { this.preferencesControls(); } })
            this.fontPreview()
          } else {
            SettingsSection({ title: this.localized($r('app.string.workspace_color_scheme')), icon: 'palette', grouped: true,
              body: () => { this.appControls(); } })
            SettingsSection({ title: this.localized($r('app.string.settings_interface_group')), icon: 'sliders', grouped: true,
              body: () => { this.sizeControls(); } })
            this.appPreview()
          }
          if (this.error) FormFeedback({ message: this.error, error: true })
        }.width('100%').padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl })
          .alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id(this.section === 'terminal' ? 'terminal-settings-page' : 'app-appearance-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
