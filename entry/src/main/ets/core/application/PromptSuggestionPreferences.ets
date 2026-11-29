import { common } from '@kit.AbilityKit';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';

export const PROMPT_SUGGESTIONS_ENABLED = 'promptSuggestionsEnabled';

/** Keep the opt-in device-local and independent of the automatic title setting. */
export class PromptSuggestionPreferences {
  private static path = '';
  private static current: boolean = false;
  private static listeners: Set<() => void> = new Set<() => void>();

  static enabled(): boolean { return PromptSuggestionPreferences.current; }
  static subscribe(listener: () => void): () => void {
    PromptSuggestionPreferences.listeners.add(listener);
    return (): void => { PromptSuggestionPreferences.listeners.delete(listener); };
  }

  private static publish(enabled: boolean): void {
    const changed = PromptSuggestionPreferences.current !== enabled;
    PromptSuggestionPreferences.current = enabled;
    AppStorage.setOrCreate(PROMPT_SUGGESTIONS_ENABLED, enabled);
    if (changed) PromptSuggestionPreferences.listeners.forEach((listener: () => void) => listener());
  }

  static initialize(context: common.UIAbilityContext): void {
    PromptSuggestionPreferences.path = context.filesDir + '/prompt-suggestions-v1.json';
    let enabled = false;
    try { enabled = readSettingsFile(PromptSuggestionPreferences.path, 128) === 'true'; } catch (_) {}
    PromptSuggestionPreferences.publish(enabled);
  }

  static setEnabled(enabled: boolean): void {
    writeSettingsFile(PromptSuggestionPreferences.path, JSON.stringify(enabled));
    PromptSuggestionPreferences.publish(enabled);
  }
}
