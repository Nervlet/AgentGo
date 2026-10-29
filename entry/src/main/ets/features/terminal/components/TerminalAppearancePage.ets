import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { SettingsSection } from '../../settings/components/SettingsSection';
import {
  TerminalPreferences, TerminalFontChoice, TerminalFontId, terminalFontChoices,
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
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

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
    Column({ space: 10 }) {
      Text($r('app.string.workspace_the_terminal_uses_its_own_dark_color_scheme')).fontSize(12).fontColor($r('app.color.text_secondary'))
      Text($r('app.string.workspace_font')).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
      Select(this.fontOptions()).id('terminal-font-select').width('100%').height(44).borderRadius(8)
        .selected(terminalFontChoices().findIndex((choice: TerminalFontChoice) => choice.id === this.preferences.fontId))
        .value(terminalFontChoice(this.preferences.fontId).label).font({ size: 14 }).fontColor($r('app.color.text_primary'))
        .backgroundColor($r('app.color.raised_background')).accessibilityText($r('app.string.workspace_terminal_font'))
        .onSelect((index: number) => { if (index >= 0 && index < terminalFontChoices().length) this.selectFont(terminalFontChoices()[index].id); })
      Row() {
        Text($r('app.string.workspace_terminal_text_size')).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(this.preferences.fontSize.toString()).id('terminal-font-size').fontSize(13).fontColor(this.accent)
      }.width('100%')
      Slider({ value: this.preferences.fontSize, min: MIN_TERMINAL_FONT_SIZE, max: MAX_TERMINAL_FONT_SIZE, step: 1 })
        .id('terminal-font-size-slider').width('100%').height(44).selectedColor(this.accent).blockColor(this.accent)
        .trackColor($r('app.color.selected_background')).accessibilityText(this.localized($r('app.string.workspace_terminal_font_range'), MIN_TERMINAL_FONT_SIZE, MAX_TERMINAL_FONT_SIZE))
        .onChange((value: number, mode: SliderChangeMode) => this.resizeTerminal(value, mode))
      Row() {
        Text(MIN_TERMINAL_FONT_SIZE.toString()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
        Blank()
        Text(MAX_TERMINAL_FONT_SIZE.toString()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
      }.width('100%')
      Text($r('app.string.workspace_you_can_also_pinch_in_the_terminal_to')).fontSize(12).fontColor($r('app.color.text_secondary'))
      Button({ type: ButtonType.Normal }) {
        ActionLabel({ label: this.localized($r('app.string.workspace_reset_to_default')), icon: 'refresh', color: $r('app.color.text_secondary') })
      }.id('terminal-appearance-reset').height(44).fontSize(13).padding({ left: 10, right: 10 })
        .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
        .enabled(this.preferences.fontId !== 'jetbrains-mono' || this.preferences.fontSize !== 14)
        .onClick(() => this.change(defaultTerminalPreferences()))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder private fontPreview() {
    Column({ space: 10 }) {
      Row() {
        Text($r('app.string.workspace_preview')).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Text(terminalFontChoice(this.preferences.fontId).label).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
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
          Text($r('app.string.workspace_terminal')).fontFamily(this.previewFamily()).fontWeight(FontWeight.Normal)
            .fontSize(this.preferences.fontSize + 'vp').fontColor($r('app.color.terminal_secondary')).maxLines(1)
        }.padding(14).alignItems(HorizontalAlign.Start)
      }.id('terminal-font-preview').width('100%').scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        .backgroundColor($r('app.color.terminal_background')).borderRadius(8).align(Alignment.TopStart)
      if (!this.previewAvailable()) {
        Text($r('app.string.workspace_the_preview_font_is_not_loaded_yet_using')).fontSize(ComponentMetrics.typeCaption).lineHeight(18).fontColor($r('app.color.warning_color'))
      } else if (this.preferences.fontId === 'system-mono') {
        Text($r('app.string.workspace_the_system_monospace_font_does_not_include_nerd')).fontSize(ComponentMetrics.typeCaption).lineHeight(18).fontColor($r('app.color.text_muted'))
      } else {
        Text($r('app.string.workspace_bundled_mono_version_with_common_terminal_icons_chinese')).fontSize(ComponentMetrics.typeCaption).lineHeight(18).fontColor($r('app.color.text_muted'))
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
      .accessibilityText(this.appearance.theme === theme ? this.localized($r('app.string.workspace_selected_label'), title) : title)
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
      .accessibilityText(this.appearance.accent === accent ? this.localized($r('app.string.workspace_selected_label'), label) : label)
      .onClick(() => this.changeAppearance(this.appearance.theme, accent, this.appearance.fontSize))
  }
  @Builder private appControls() {
    Column({ space: 16 }) {
      Text($r('app.string.workspace_color_scheme')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
      Row({ space: 8 }) {
        this.themeOption('system', this.localized($r('app.string.workspace_follow_system')))
        this.themeOption('light', this.localized($r('app.string.workspace_light')))
        this.themeOption('dark', this.localized($r('app.string.workspace_dark')))
      }.width('100%')
      Row() {
        Text($r('app.string.workspace_accent_color')).fontSize(ComponentMetrics.typeLabel).fontColor($r('app.color.text_primary')).layoutWeight(1)
        this.accentOption('violet', this.localized($r('app.string.workspace_purple'))); this.accentOption('blue', this.localized($r('app.string.workspace_blue'))); this.accentOption('green', this.localized($r('app.string.workspace_green')))
      }.width('100%').padding({ top: ComponentMetrics.spaceMd })
    }.width('100%').padding({ bottom: ComponentMetrics.spaceLg }).alignItems(HorizontalAlign.Start)
      .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
    this.zoomControls()
    Column({ space: 8 }) {
      Row() {
        Text($r('app.string.workspace_interface_text_size')).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Text(this.appearance.fontSize.toString()).fontSize(13).fontColor(this.accent)
      }.width('100%')
      Text($r('app.string.workspace_adjust_text_size_without_changing_control_sizes')).fontSize(12).fontColor($r('app.color.text_secondary'))
      Slider({ value: this.appearance.fontSize, min: MIN_APP_FONT_SIZE, max: MAX_APP_FONT_SIZE, step: 1 }).id('app-font-size-slider')
        .width('100%').height(44).selectedColor(this.accent).blockColor(this.accent).trackColor($r('app.color.selected_background'))
        .accessibilityText(this.localized($r('app.string.workspace_interface_font_range'), MIN_APP_FONT_SIZE, MAX_APP_FONT_SIZE))
        .onChange((value: number, mode: SliderChangeMode) => {
          this.changeAppearance(this.appearance.theme, this.appearance.accent, value, false);
          if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) this.flush();
        })
      Row() { Text(MIN_APP_FONT_SIZE.toString()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')); Blank(); Text(MAX_APP_FONT_SIZE.toString()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted')) }.width('100%')
      Button($r('app.string.workspace_reset_font_size'), { type: ButtonType.Normal }).id('app-font-size-reset').height(44)
        .fontSize(13).fontColor($r('app.color.text_secondary')).backgroundColor(Color.Transparent)
        .enabled(this.appearance.fontSize !== 14)
        .onClick(() => this.changeAppearance(this.appearance.theme, this.appearance.accent, 14))
    }.width('100%').padding({ bottom: ComponentMetrics.spaceLg }).alignItems(HorizontalAlign.Start)
      .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
  }
  @Builder private zoomControls() {
    Column({ space: 8 }) {
      Text($r('app.string.workspace_interface_scale')).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text($r('app.string.workspace_pinch_on_the_main_interface_to_scale_it'))
        .fontSize(12).fontColor($r('app.color.text_secondary'))
      Row({ space: 12 }) {
        Button('−', { type: ButtonType.Normal }).id('app-zoom-out').width(44).height(44)
          .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary')).borderRadius(ComponentMetrics.controlRadius)
          .accessibilityText($r('app.string.workspace_zoom_out_interface')).enabled(this.zoomAvailable && this.zoomPercent > MIN_APP_ZOOM)
          .onClick(() => this.changeZoom(this.zoomPercent - APP_ZOOM_STEP))
        Text(this.zoomPercent + '%').id('app-zoom-percent').fontSize(17).fontColor(this.accent)
          .textAlign(TextAlign.Center).layoutWeight(1).accessibilityText(this.localized($r('app.string.workspace_interface_scale_percent'), this.zoomPercent))
        Button('+', { type: ButtonType.Normal }).id('app-zoom-in').width(44).height(44)
          .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary')).borderRadius(ComponentMetrics.controlRadius)
          .accessibilityText($r('app.string.workspace_zoom_in_interface')).enabled(this.zoomAvailable && this.zoomPercent < MAX_APP_ZOOM)
          .onClick(() => this.changeZoom(this.zoomPercent + APP_ZOOM_STEP))
      }.width('100%')
      Button($r('app.string.workspace_reset_to_100'), { type: ButtonType.Normal }).id('app-zoom-reset').height(44)
        .fontSize(13).fontColor($r('app.color.text_secondary')).backgroundColor(Color.Transparent)
        .enabled(this.zoomAvailable && this.zoomPercent !== 100).onClick(() => this.changeZoom(100))
      if (!this.zoomAvailable) Text($r('app.string.workspace_interface_scaling_is_not_currently_supported_by_this')).fontSize(12).fontColor($r('app.color.text_secondary'))
      if (this.zoomError || this.zoomRuntimeError) {
        Text(this.zoomError || this.zoomRuntimeError).fontSize(12).fontColor($r('app.color.error_color'))
        Button($r('app.string.workspace_retry_save'), { type: ButtonType.Normal }).height(44).enabled(this.zoomAvailable)
          .onClick(() => this.changeZoom(this.zoomPercent))
      }
    }.width('100%').padding({ bottom: ComponentMetrics.spaceLg }).alignItems(HorizontalAlign.Start)
      .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
  }
  @Builder private livePreview() {
    Column({ space: 18 }) {
      Column({ space: 6 }) {
        Text('AgentGo').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text($r('app.string.workspace_connect_to_a_host_and_start_your_next')).fontSize(13).lineHeight(20).fontColor($r('app.color.text_secondary'))
        Text($r('app.string.workspace_this_text_updates_as_you_adjust_the_interface')).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
      }.width('100%').padding(14).borderRadius(10).backgroundColor($r('app.color.raised_background')).alignItems(HorizontalAlign.Start)
      this.fontPreview()
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  build() {
    Column() {
      SettingsHeader({ title: this.localized($r('app.string.workspace_app_appearance')), backVisible: this.rootBackVisible, onBack: this.onClose })
      Scroll() {
        Column({ space: ComponentMetrics.spaceXl }) {
          this.appControls()
          SettingsSection({ title: this.localized($r('app.string.workspace_terminal_font')), body: () => { this.preferencesControls(); } })
          SettingsSection({ title: this.localized($r('app.string.workspace_live_preview')), body: () => { this.livePreview(); } })
          if (this.error) Text(this.error).fontSize(12).lineHeight(19).fontColor($r('app.color.error_color'))
        }.width('100%').padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start)
      }.layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('terminal-appearance-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
