import { SettingsSection } from './SettingsSection';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { localized } from '../../../shared/i18n/Localization';
import { PageHeader } from '../../../shared/components/PageHeader';
import { SettingsLanguagePicker } from './SettingsLanguagePicker';
import { SessionNamingSetting } from './SessionNamingSetting';
import { PromptSuggestionSetting } from './PromptSuggestionSetting';

@Component
export struct GeneralSettingsPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop rootBackVisible: boolean = true;
  onClose: () => void = (): void => {};

  private label(resource: Resource): string {
    this.appLanguageRevision;
    return localized(resource);
  }
  @Builder private language() { SettingsLanguagePicker() }
  @Builder private sessions() {
    SessionNamingSetting()
    Divider().strokeWidth(0.5).color($r('app.color.settings_divider'))
    PromptSuggestionSetting()
  }

  build() {
    Column() {
      PageHeader({ settingsStyle: true,
        title: this.label($r('app.string.settings_general_preferences')), level: 2, backVisible: this.rootBackVisible,
        backLabel: this.label($r('app.string.settings_settings_184')), onBack: this.onClose }).margin({ bottom: M.spaceLg })
      Scroll() {
        Column() {
          SettingsSection({ title: this.label($r('app.string.settings_interface_group')), icon: 'sliders', grouped: true,
            body: () => { this.language(); } })
          SettingsSection({ title: this.label($r('app.string.settings_sessions')), icon: 'messages', grouped: true,
            body: () => { this.sessions(); } })
        }.width('100%').padding({ left: M.pageInset, right: M.pageInset, bottom: M.spaceXl })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('settings-general-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
