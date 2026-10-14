import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import {
  TerminalPreferences, copyTerminalPreferences, defaultTerminalPreferences, validTerminalPreferences
} from './TerminalPreferences';

/** Small, independent appearance settings. Writes commit before the live preference changes. */
export class TerminalPreferencesStore {
  private path: string;
  private current: TerminalPreferences = defaultTerminalPreferences();
  private loaded: boolean = false;

  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/terminal-preferences-v1.json'; }

  load(): TerminalPreferences {
    if (!this.loaded) {
      if (fileIo.accessSync(this.path)) {
        if (fileIo.statSync(this.path).size > 4096) throw new Error(localized($r('app.string.settings_core_terminal_appearance_settings_are_too_large_the_original_file_8')));
        let value: TerminalPreferences;
        try { value = JSON.parse(fileIo.readTextSync(this.path)) as TerminalPreferences; }
        catch (_) { throw new Error(localized($r('app.string.settings_core_cannot_read_terminal_appearance_settings_select_the_font_aga_9'))); }
        if (!validTerminalPreferences(value)) throw new Error(localized($r('app.string.settings_core_invalid_terminal_appearance_settings_select_the_font_again_10')));
        this.current = copyTerminalPreferences(value);
      }
      this.loaded = true;
    }
    return copyTerminalPreferences(this.current);
  }

  save(value: TerminalPreferences): void {
    if (!validTerminalPreferences(value)) throw new Error(localized($r('app.string.settings_core_choose_a_supported_font_and_a_size_from_8_to_22_11')));
    const next = copyTerminalPreferences(value);
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify(next));
    const file = fileIo.openSync(this.path + '.tmp', fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      let offset: number = 0;
      while (offset < bytes.length) {
        const written = fileIo.writeSync(file.fd, bytes.slice(offset).buffer);
        if (written <= 0) throw new Error(localized($r('app.string.settings_core_terminal_appearance_has_not_been_saved_try_again_12')));
        offset += written;
      }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(this.path + '.tmp', this.path);
    this.current = next; this.loaded = true;
  }
}
