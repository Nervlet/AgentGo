import { localized } from '../i18n/Localization';
/** Shared discard confirmation; the owning route decides whether navigation may proceed. */
@Component
export struct NavigationGuardBar {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop visible: boolean = false;
  onContinue: () => void = (): void => {};
  onDiscard: () => void = (): void => {};
  build() {
    if (this.visible) {
      Column({ space: 4 }) {
        Text(this.localized($r('app.string.app_discard_unsaved_changes_and_leave_135'))).fontSize(13).fontColor($r('app.color.text_primary'))
        Column({ space: 4 }) {
          Button(this.localized($r('app.string.app_keep_editing_136')), { type: ButtonType.Normal }).height(44).width('100%').fontSize(13).onClick(() => this.onContinue())
          Button(this.localized($r('app.string.app_discard_changes_137')), { type: ButtonType.Normal }).height(44).width('100%').fontSize(13).onClick(() => this.onDiscard())
        }.width('100%')
      }.width('100%').padding(12).backgroundColor($r('app.color.raised_background'))
    }
  }
}
