import { FormFeedback } from '../../../shared/components/FormFeedback';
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
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween, alignItems: ItemAlign.Center }) {
        Text($r('app.string.settings_language')).fontSize(M.typeBody).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).padding({ right: M.spaceSm, top: M.spaceXs, bottom: M.spaceXs })
        Select(this.options()).id('settings-language').selected(this.selectedIndex()).value(this.options()[this.selectedIndex()].value)
          .font({ size: M.typeBody }).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.settings_selected'))
          .borderRadius(M.controlRadius).constraintSize({ minHeight: M.touchSize, maxWidth: '100%' })
          .accessibilityText($r('app.string.settings_language')).onSelect((index: number): void => this.select(index))
      }.width('100%')
      if (this.error || this.savedError) FormFeedback({ message: this.error || this.savedError, error: true })
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: M.spaceMd, bottom: M.spaceMd })
  }
}
