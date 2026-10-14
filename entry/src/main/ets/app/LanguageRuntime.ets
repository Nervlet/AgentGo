import { TaskSurfaceRuntime } from './TaskSurfaceRuntime';
import { common } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';
import { configureLocalization, localized } from '../shared/i18n/Localization';
import { readSettingsFile, writeSettingsFile } from '../core/storage/SettingsFile';

interface LanguagePreference { language: string; }

/** Language changes update resources in place; they never reload pages, sessions or terminals. */
export class LanguageRuntime {
  private static context?: common.UIAbilityContext;
  private static selected: string = 'system';
  private static applied: string = '';
  private static windowReady: boolean = false;

  static preference(): string { return LanguageRuntime.selected; }
  private static effective(preference: string): string {
    return preference === 'system' ? i18n.System.getSystemLanguage() : preference;
  }
  private static read(context: common.Context): string {
    const source = readSettingsFile(context.filesDir + '/app-language.json', 1024);
    if (!source) return 'system';
    const preference = (JSON.parse(source) as LanguagePreference).language;
    if (preference !== 'system' && preference !== 'zh-Hans' && preference !== 'en') {
      throw new Error('Unsupported language preference');
    }
    return preference;
  }
  static configure(context: common.UIAbilityContext): void {
    LanguageRuntime.windowReady = false;
    LanguageRuntime.applied = '';
    LanguageRuntime.context = context;
    LanguageRuntime.selected = 'system';
    AppStorage.setOrCreate('appLanguageError', '');
    configureLocalization(context.resourceManager, i18n.System.getSystemLanguage());
    try { LanguageRuntime.selected = LanguageRuntime.read(context); }
    catch (_) { AppStorage.setOrCreate('appLanguageError', localized($r('app.string.language_load_failed'))); }
    configureLocalization(context.resourceManager, LanguageRuntime.effective(LanguageRuntime.selected));
    AppStorage.setOrCreate('appLanguageRevision', AppStorage.get<number>('appLanguageRevision') ?? 0);
  }
  static configureForm(context: common.Context): void {
    let preference: string = 'system';
    try { preference = LanguageRuntime.read(context); } catch (_) { /* Preserve an unreadable preference file. */ }
    configureLocalization(context.resourceManager, LanguageRuntime.effective(preference));
  }
  static detach(): void {
    LanguageRuntime.windowReady = false;
    LanguageRuntime.applied = '';
  }
  static attach(): void {
    LanguageRuntime.windowReady = true;
    LanguageRuntime.refresh();
  }
  static refresh(force: boolean = false): void {
    const context = LanguageRuntime.context;
    if (!context || !LanguageRuntime.windowReady) return;
    const language = LanguageRuntime.effective(LanguageRuntime.selected);
    if (!force && language === LanguageRuntime.applied) return;
    // Set the guard before setLanguage: it can deliver a configuration callback synchronously.
    const previous = LanguageRuntime.applied;
    LanguageRuntime.applied = language;
    try {
      context.getApplicationContext().setLanguage(language);
      configureLocalization(context.resourceManager, language);
      AppStorage.setOrCreate('appLanguageRevision', (AppStorage.get<number>('appLanguageRevision') ?? 0) + 1);
      TaskSurfaceRuntime.languageChanged();
    } catch (error) { LanguageRuntime.applied = previous; throw error as Error; }
  }
  static setPreference(value: string): void {
    if (value !== 'system' && value !== 'zh-Hans' && value !== 'en') throw new Error('Unsupported language preference');
    const context = LanguageRuntime.context;
    if (!context || !LanguageRuntime.windowReady) throw new Error('Language settings are not ready');
    if (value === LanguageRuntime.selected) return;
    const previous = LanguageRuntime.selected;
    try {
      // The durable preference also serves the independent form extension process.
      writeSettingsFile(context.filesDir + '/app-language.json', JSON.stringify({ language: value } as LanguagePreference));
      i18n.System.setAppPreferredLanguage(value === 'system' ? 'default' : value);
      LanguageRuntime.selected = value;
      LanguageRuntime.refresh(true);
      AppStorage.setOrCreate('appLanguageError', '');
    } catch (error) {
      LanguageRuntime.selected = previous;
      try {
        writeSettingsFile(context.filesDir + '/app-language.json', JSON.stringify({ language: previous } as LanguagePreference));
        i18n.System.setAppPreferredLanguage(previous === 'system' ? 'default' : previous);
        LanguageRuntime.applied = '';
        LanguageRuntime.refresh();
      } catch (_) { /* Keep the original failure visible; do not terminate running work. */ }
      throw error as Error;
    }
  }
}
