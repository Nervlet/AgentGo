import { localized } from '../../../shared/i18n/Localization';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';

/** Settings and archive recovery are peer destinations. */
@Component
export struct ProjectSidebarFooter {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  onArchives: () => void = (): void => {};
  onSettings: () => void = (): void => {};

  @Builder private action(id: string, label: Resource, icon: string, description: Resource, action: () => void) {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row({ space: 6 }) {
        WorkbenchIcon({ name: icon, iconSize: 16, strokeWidth: 1.6, color: $r('app.color.text_muted') })
        Text(this.localized(label)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
      }.width('100%').justifyContent(FlexAlign.Center)
    }.id(id).layoutWeight(1).constraintSize({ minHeight: ComponentMetrics.touchSize }).padding(0).borderRadius(ComponentMetrics.controlRadius)
      .backgroundColor(Color.Transparent).hoverEffect(HoverEffect.Highlight)
      .accessibilityText(this.localized(description)).onClick(action)
  }

  build() {
    Row() {
      this.action('drawer-settings', $r('app.string.chat_settings'), 'settings', $r('app.string.chat_settings'), this.onSettings)
      this.action('drawer-archives', $r('app.string.chat_archive'), 'archive', $r('app.string.chat_archived_chats_483'), this.onArchives)
    }.id('project-sidebar-footer').width('100%').padding({ left: 8, right: 8, top: 4, bottom: 4 })
      .border({ width: { top: 0.5 }, color: $r('app.color.subtle_border') })
  }
}
