import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { localized } from '../../../shared/i18n/Localization';
import { PageHeader } from '../../../shared/components/PageHeader';
import { SettingsLanguagePicker } from './SettingsLanguagePicker';
import { SessionNamingSetting } from './SessionNamingSetting';
import { SettingsRow } from './SettingsRow';
import { CloudSyncSettings } from './CloudSyncSettings';

@Component
export struct GeneralSettingsPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop rootBackVisible: boolean = true;
  onClose: () => void = (): void => {};
  onSetup: () => void = (): void => {};

  private title(): string {
    this.appLanguageRevision;
    return localized($r('app.string.settings_general_preferences'));
  }
  private parentTitle(): string {
    this.appLanguageRevision;
    return localized($r('app.string.settings_settings_184'));
  }

  build() {
    Column() {
      PageHeader({ title: this.title(), level: 2, backVisible: this.rootBackVisible, backLabel: this.parentTitle(), onBack: this.onClose })
      Scroll() {
        Column() {
          SettingsLanguagePicker()
          SessionNamingSetting()
          CloudSyncSettings()
          SettingsRow({ rowId: 'settings-setup-guide', title: localized($r('app.string.first_run_settings_entry')),
            icon: 'server', onOpen: this.onSetup })
        }.width('100%').padding({ left: M.pageInset, right: M.pageInset, bottom: M.spaceXl })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('settings-general-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
