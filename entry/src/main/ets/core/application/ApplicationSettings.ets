import { common } from '@kit.AbilityKit';
import { TerminalPreferences, copyTerminalPreferences } from '../../features/terminal/model/TerminalPreferences';
import { TerminalPreferencesStore } from '../../features/terminal/service/TerminalPreferencesStore';

/** Shared by the settings controls and application tools; previews are intentionally transient. */
export class ApplicationSettings {
  private store: TerminalPreferencesStore;
  constructor(context: common.UIAbilityContext) { this.store = new TerminalPreferencesStore(context); }
  terminal(): TerminalPreferences { return this.store.load(); }
  previewTerminal(value: TerminalPreferences): void {
    AppStorage.setOrCreate<TerminalPreferences>('terminalPreferences', copyTerminalPreferences(value));
  }
  saveTerminal(value: TerminalPreferences): void {
    this.store.save(value); this.previewTerminal(value);
  }
}
