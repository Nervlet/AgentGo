import { AppBrand } from '../../../shared/components/AppBrand';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { BuildVersions } from '../model/BuildVersions';
import { SettingsHeader } from './SettingsHeader';

@Component
export struct AboutPage {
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
      Text('手机端').fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_muted'))
        .width('100%').padding({ top: 4, bottom: 8 })
      this.versionRow('Pi Agent Core', BuildVersions.mobilePiCore)
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      this.versionRow('Pi AI', BuildVersions.mobilePiAi)
    }.width('100%').padding(16).borderRadius(ComponentMetrics.surfaceRadius)
      .backgroundColor($r('app.color.component_surface'))
      .border({ width: 0.5, color: $r('app.color.component_border'), radius: ComponentMetrics.surfaceRadius })
  }

  @Builder private remoteVersions() {
    Column() {
      Text('远程运行包').fontSize(12).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_muted'))
        .width('100%').padding({ top: 4, bottom: 8 })
      this.versionRow('Pi Coding Agent', BuildVersions.remotePi)
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      this.versionRow('AgentGo Remote', BuildVersions.remoteRuntime)
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
      this.versionRow('Node.js', BuildVersions.remoteNode)
      Text('此 App 内置的运行包版本。连接机器时检查并部署，有运行中的任务时，需等空闲后重连更新。')
        .fontSize(12).lineHeight(19).fontColor($r('app.color.text_muted')).width('100%').padding({ top: 10 })
    }.width('100%').padding(16).borderRadius(ComponentMetrics.surfaceRadius)
      .backgroundColor($r('app.color.component_surface'))
      .border({ width: 0.5, color: $r('app.color.component_border'), radius: ComponentMetrics.surfaceRadius })
  }

  build() {
    Column() {
      SettingsHeader({ title: '关于 AgentGo', backVisible: this.rootBackVisible, onBack: this.onClose })
      Scroll() {
        Column({ space: 14 }) {
          Column({ space: 10 }) {
            AppBrand({ iconSize: 48, textSize: 24 })
            Text('版本 ' + BuildVersions.appVersion + ' · 构建 ' + BuildVersions.appBuild)
              .fontSize(12).fontColor($r('app.color.text_secondary'))
          }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: 8, bottom: 12 })
          this.phoneVersions()
          this.remoteVersions()
        }.width('100%').constraintSize({ maxWidth: 640 }).padding({ left: 20, right: 20, bottom: 24 })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('settings-about-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
