import { localized } from '../../../shared/i18n/Localization';
import { AppBrand } from '../../../shared/components/AppBrand';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { BuildVersions } from '../model/BuildVersions';
import { SettingsHeader } from './SettingsHeader';

@Component
export struct AboutPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop rootBackVisible: boolean = true;
  onClose: () => void = (): void => {};

  @Builder private versionRow(label: string, value: string) {
    Row({ space: 16 }) {
      Text(label).fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Text(value).fontSize(13).fontFamily('monospace').fontColor($r('app.color.text_primary'))
        .textAlign(TextAlign.End)
    }.width('100%').constraintSize({ minHeight: 44 })
  }

  @Builder private phoneVersions() {
    Column() {
      Text(this.localized($r('app.string.settings_on_device_116'))).fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_muted'))
        .width('100%').padding({ top: 4, bottom: 8 })
      this.versionRow('Pi Durable', BuildVersions.mobilePiDurable)
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      this.versionRow('Pi AI', BuildVersions.mobilePiAi)
    }.width('100%').padding({ top: ComponentMetrics.spaceMd, bottom: ComponentMetrics.spaceMd })
  }

  @Builder private remoteVersions() {
    Column() {
      Text(this.localized($r('app.string.settings_remote_runtime_117'))).fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_muted'))
        .width('100%').padding({ top: 4, bottom: 8 })
      this.versionRow('Pi Coding Agent', BuildVersions.remotePi)
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      this.versionRow('AgentGo Remote', BuildVersions.remoteRuntime)
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      this.versionRow('Node.js', BuildVersions.remoteNode)
      Text(this.localized($r('app.string.settings_runtime_bundled_with_this_app_checked_and_deployed_when_connectin_118')))
        .fontSize(12).lineHeight(19).fontColor($r('app.color.text_muted')).width('100%').padding({ top: 10 })
    }.width('100%').padding({ top: ComponentMetrics.spaceMd, bottom: ComponentMetrics.spaceMd })
  }

  build() {
    Column() {
      SettingsHeader({ title: this.localized($r('app.string.settings_about_agentgo_119')), backVisible: this.rootBackVisible, onBack: this.onClose })
      Scroll() {
        Column({ space: 14 }) {
          Column({ space: 10 }) {
            AppBrand({ iconSize: 48, textSize: 24 })
            Text(this.localized($r('app.string.settings_version_build'), BuildVersions.appVersion, BuildVersions.appBuild))
              .fontSize(12).fontColor($r('app.color.text_secondary'))
          }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 8, bottom: 12 })
          this.phoneVersions()
          this.remoteVersions()
        }.width('100%').padding({ left: 20, right: 20, bottom: 24 })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('settings-about-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
