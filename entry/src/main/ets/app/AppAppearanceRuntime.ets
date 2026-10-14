import { localized } from '../shared/i18n/Localization';
import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { AppAppearance, copyAppAppearance, defaultAppAppearance, validAppAppearance, appAccentColor, appAccentBackground } from '../core/settings/AppAppearance';
import { AppAppearanceStore } from '../core/settings/AppAppearanceStore';

export class AppAppearanceRuntime {
  private static context?: common.UIAbilityContext;
  private static store?: AppAppearanceStore;
  private static current: AppAppearance = defaultAppAppearance();
  private static saved: AppAppearance = defaultAppAppearance();
  static configure(context: common.UIAbilityContext): void {
    AppAppearanceRuntime.context = context; AppAppearanceRuntime.store = new AppAppearanceStore(context);
    try { AppAppearanceRuntime.saved = AppAppearanceRuntime.store.load(); }
    catch (_) { AppStorage.setOrCreate('appAppearanceError', localized($r('app.string.app_could_not_read_appearance_settings_using_the_default_appearance_0'))); }
    AppAppearanceRuntime.apply(AppAppearanceRuntime.saved, true);
  }
  static preferences(): AppAppearance { return copyAppAppearance(AppAppearanceRuntime.current); }
  static refreshColors(dark: boolean): void {
    AppStorage.setOrCreate('appAccentColor', appAccentColor(AppAppearanceRuntime.current.accent, dark));
    AppStorage.setOrCreate('appAccentBackground', appAccentBackground(AppAppearanceRuntime.current.accent, dark));
    AppStorage.setOrCreate('appAccentContent', dark ? '#11151C' : '#FFFFFF');
  }
  private static apply(value: AppAppearance, force: boolean = false): void {
    if (!validAppAppearance(value)) throw new Error(localized($r('app.string.app_invalid_appearance_settings_1')));
    const previous = AppAppearanceRuntime.current;
    AppAppearanceRuntime.current = copyAppAppearance(value);
    const context = AppAppearanceRuntime.context?.getApplicationContext();
    if (force || previous.theme !== value.theme) {
      context?.setColorMode(value.theme === 'system' ? ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET :
        value.theme === 'dark' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK : ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
    }
    if (force || previous.fontSize !== value.fontSize) context?.setFontSizeScale(value.fontSize / 14);
    AppAppearanceRuntime.refreshColors(value.theme === 'dark' || (value.theme === 'system' && (AppStorage.get<boolean>('isDarkMode') ?? false)));
    AppStorage.setOrCreate<AppAppearance>('appAppearance', copyAppAppearance(value));
  }
  static preview(value: AppAppearance): void { AppAppearanceRuntime.apply(value); }
  static save(value: AppAppearance): void {
    if (!AppAppearanceRuntime.store) throw new Error(localized($r('app.string.app_appearance_settings_are_not_ready_2')));
    AppAppearanceRuntime.store.save(value); AppAppearanceRuntime.saved = copyAppAppearance(value); AppAppearanceRuntime.apply(value);
  }
  static commitPreview(): void {
    if (JSON.stringify(AppAppearanceRuntime.current) === JSON.stringify(AppAppearanceRuntime.saved)) return;
    try { AppAppearanceRuntime.save(AppAppearanceRuntime.current); }
    catch (error) { AppAppearanceRuntime.apply(AppAppearanceRuntime.saved); throw error as Error; }
  }
}
