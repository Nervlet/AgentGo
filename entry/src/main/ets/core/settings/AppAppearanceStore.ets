import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { AppAppearance, copyAppAppearance, defaultAppAppearance, validAppAppearance } from './AppAppearance';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';

export class AppAppearanceStore {
  private path: string;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/app-appearance-v1.json'; }
  load(): AppAppearance {
    const text = readSettingsFile(this.path, 4096);
    if (text === undefined) return defaultAppAppearance();
    const value = JSON.parse(text) as AppAppearance;
    if (!validAppAppearance(value)) throw new Error(localized($r('app.string.settings_core_invalid_app_appearance_settings_the_original_file_is_preserv_0')));
    return copyAppAppearance(value);
  }
  save(value: AppAppearance): void {
    if (!validAppAppearance(value)) throw new Error(localized($r('app.string.settings_core_choose_a_supported_appearance_and_an_interface_font_size_fro_1')));
    writeSettingsFile(this.path, JSON.stringify(copyAppAppearance(value)));
  }
}
