import { common } from '@kit.AbilityKit';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';

export const PROMPT_SUGGESTIONS_ENABLED = 'promptSuggestionsEnabled';

/** Keep the opt-in device-local and independent of the automatic title setting. */
export class PromptSuggestionPreferences {
  private static path = '';

  static initialize(context: common.UIAbilityContext): void {
    PromptSuggestionPreferences.path = context.filesDir + '/prompt-suggestions-v1.json';
    let enabled = false;
    try { enabled = readSettingsFile(PromptSuggestionPreferences.path, 128) === 'true'; } catch (_) {}
    AppStorage.setOrCreate(PROMPT_SUGGESTIONS_ENABLED, enabled);
  }

  static setEnabled(enabled: boolean): void {
    writeSettingsFile(PromptSuggestionPreferences.path, JSON.stringify(enabled));
    AppStorage.setOrCreate(PROMPT_SUGGESTIONS_ENABLED, enabled);
  }
}
