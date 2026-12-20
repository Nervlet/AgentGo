import { localized } from '../../../shared/i18n/Localization';
import { HuaweiSignIn } from './HuaweiSignIn';
import { PageHeader } from '../../../shared/components/PageHeader';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';

@Component
export struct HuaweiAccountPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private title(): string { this.appLanguageRevision; return localized($r('app.string.identity_title')); }
  @Prop rootBackVisible: boolean = true;
  onClose: () => void = () => {};
  build() {
    Column() {
      PageHeader({ settingsStyle: true,
        title: this.title(), level: 2, backVisible: this.rootBackVisible, onBack: this.onClose })
      Scroll() {
        HuaweiSignIn().padding(M.pageInset)
      }.layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('settings-huawei-account').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
