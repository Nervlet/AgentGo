import { localized } from '../../../shared/i18n/Localization';
import { PromptSuggestionPreferences } from '../../../core/application/PromptSuggestionPreferences';
import { FeatureSwitchRow } from './FeatureSwitchRow';

@Component
export struct PromptSuggestionSetting {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @StorageProp('promptSuggestionsEnabled') private suggestionsEnabled: boolean = false;
  @State private saveFailed: boolean = false;

  private text(resource: Resource): string { this.appLanguageRevision; return localized(resource); }

  build() {
    FeatureSwitchRow({ rowId: 'prompt-suggestions', title: this.text($r('app.string.settings_prompt_suggestions')),
      description: this.text($r('app.string.settings_prompt_suggestions_description')), switchOn: this.suggestionsEnabled, canToggle: true,
      error: this.saveFailed ? this.text($r('app.string.settings_could_not_save_try_again_139')) : '',
      onToggle: (value: boolean): void => {
        if (value === this.suggestionsEnabled) return;
        try { PromptSuggestionPreferences.setEnabled(value); this.saveFailed = false; }
        catch (_) { this.saveFailed = true; }
      } })
  }
}
