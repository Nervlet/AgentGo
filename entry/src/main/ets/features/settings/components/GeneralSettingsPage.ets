import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { localized } from '../../../shared/i18n/Localization';
import { SettingsHeader } from './SettingsHeader';
import { SettingsLanguagePicker } from './SettingsLanguagePicker';

@Component
export struct GeneralSettingsPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop rootBackVisible: boolean = true;
  onClose: () => void = (): void => {};

  private title(): string {
    this.appLanguageRevision;
    return localized($r('app.string.settings_general_preferences'));
  }

  build() {
    Column() {
      SettingsHeader({ title: this.title(), backVisible: this.rootBackVisible, onBack: this.onClose })
      Scroll() {
        Column() {
          SettingsLanguagePicker()
        }.width('100%').padding({ left: M.pageInset, right: M.pageInset, bottom: M.spaceXl })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('settings-general-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
