import { localized } from '../../../shared/i18n/Localization';
import { AppBrand } from '../../../shared/components/AppBrand';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { BuildVersions } from '../model/BuildVersions';
import { PageHeader } from '../../../shared/components/PageHeader';
import { FormAction } from '../../../shared/components/FormAction';

@Component
export struct AboutPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop rootBackVisible: boolean = true;
  @State private technicalExpanded: boolean = true;
  onClose: () => void = (): void => {};

  @Builder private versionRow(label: string, value: string) {
    Row({ space: ComponentMetrics.spaceLg }) {
      Text(label).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_secondary')).layoutWeight(1)
      Text(value).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).textAlign(TextAlign.End)
    }.width('100%').constraintSize({ minHeight: ComponentMetrics.touchSize })
  }

  @Builder private groupTitle(title: string) {
    Text(title).fontSize(ComponentMetrics.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary'))
      .width('100%').padding({ bottom: ComponentMetrics.spaceXs })
  }

  @Builder private phoneVersions() {
    Column() {
      this.groupTitle(this.localized($r('app.string.settings_on_device_116')))
      this.versionRow('Pi Durable', BuildVersions.mobilePiDurable)
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      this.versionRow('Pi AI', BuildVersions.mobilePiAi)
    }.width('100%')
  }

  @Builder private remoteVersions() {
    Column() {
      this.groupTitle(this.localized($r('app.string.settings_remote_runtime_117')))
      this.versionRow('Pi Coding Agent', BuildVersions.remotePi)
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      this.versionRow('AgentGo Remote', BuildVersions.remoteRuntime)
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      this.versionRow('Node.js', BuildVersions.remoteNode)
      Text(this.localized($r('app.string.settings_runtime_bundled_with_this_app_checked_and_deployed_when_connectin_118')))
        .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        .width('100%').padding({ top: ComponentMetrics.spaceSm })
    }.width('100%')
  }

  build() {
    Column() {
      PageHeader({ settingsStyle: true,
        title: this.localized($r('app.string.settings_about_agentgo_119')), level: 2, backVisible: this.rootBackVisible,
        backLabel: this.localized($r('app.string.settings_settings_184')), onBack: this.onClose }).margin({ bottom: ComponentMetrics.spaceLg })
      Scroll() {
        Column({ space: ComponentMetrics.spaceXl }) {
          Column({ space: ComponentMetrics.spaceSm }) {
            AppBrand({ iconSize: 40, textSize: ComponentMetrics.typeHeading })
            Text(this.localized($r('app.string.settings_version_build'), BuildVersions.appVersion, BuildVersions.appBuild))
              .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: ComponentMetrics.spaceSm })
          // Component versions are for troubleshooting, so they stay folded away.
          FormAction({ actionId: 'about-technical', label: this.localized($r('app.string.settings_technical_information')), quiet: true,
            icon: this.technicalExpanded ? 'chevron-down' : 'chevron-right', onAction: (): void => { this.technicalExpanded = !this.technicalExpanded; } })
          if (this.technicalExpanded) {
            this.phoneVersions()
            this.remoteVersions()
          }
        }.width('100%').padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('settings-about-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
