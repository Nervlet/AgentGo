import { LanguageRuntime } from '../../../app/LanguageRuntime';
import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

@Component
export struct SettingsLanguagePicker {
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @State private error: string = '';
  @StorageProp('appLanguageError') private savedError: string = '';

  private options(): SelectOption[] {
    this.appLanguageRevision;
    return [{ value: this.localized($r('app.string.settings_follow_system')) }, { value: '简体中文' }, { value: 'English' }];
  }
  private selectedIndex(): number {
    this.appLanguageRevision;
    return LanguageRuntime.preference() === 'zh-Hans' ? 1 : LanguageRuntime.preference() === 'en' ? 2 : 0;
  }
  private select(index: number): void {
    try {
      LanguageRuntime.setPreference(index === 1 ? 'zh-Hans' : index === 2 ? 'en' : 'system');
      this.error = '';
    } catch (_) { this.error = this.localized($r('app.string.settings_language_save_failed')); }
  }
  build() {
    Column({ space: M.spaceSm }) {
      Text($r('app.string.settings_language')).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary')).width('100%')
      Select(this.options()).id('settings-language').selected(this.selectedIndex())
        .value(this.options()[this.selectedIndex()].value).width('100%').constraintSize({ minHeight: M.touchSize })
        .accessibilityText($r('app.string.settings_language')).onSelect((index: number): void => this.select(index))
      if (this.error || this.savedError) Text(this.error || this.savedError).fontSize(M.typeCaption).fontColor($r('app.color.error_color')).width('100%')
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: M.spaceMd, bottom: M.spaceMd })
  }
}
