import { AppIdentityRuntime } from '../../../core/identity/AppIdentityRuntime';
import { IdentityView, identityFailureText } from '../../../core/identity/HuaweiIdentity';
import { AppBrand } from '../../../shared/components/AppBrand';
import { PageHeader } from '../../../shared/components/PageHeader';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { localized } from '../../../shared/i18n/Localization';

/** One application entry surface; temporary reauthorization never owns the underlying workbench. */
@Component
export struct HuaweiLoginPage {
  @StorageProp('appIdentity') private identity: IdentityView = { phase: 'checking', failure: '', entry: 'restoring' };
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  @Prop availableWidth: number = 400;
  @Prop canGoBack: boolean = false;
  @Prop noticeOpen: boolean = false;
  onBack: () => void = () => {};
  onNotice: (open: boolean) => void = () => {};
  private text(resource: Resource): string { this.appLanguageRevision; return localized(resource); }
  private failure(): string { this.appLanguageRevision; return identityFailureText(this.identity.failure); }
  private busy(): boolean { return this.identity.phase === 'checking' || this.identity.phase === 'signingIn'; }
  private contentWidth(): number { return Math.max(0, Math.min(M.identityContentMaxWidth, this.availableWidth - M.pageInset * 2)); }

  @Builder private privacy() {
    Column() {
      PageHeader({ title: this.text($r('app.string.identity_notice_title')), level: 3, backVisible: true,
        backId: 'identity-notice-back', onBack: () => this.onNotice(false) })
      Scroll() {
        Column({ space: M.spaceLg }) {
          Text(this.text($r('app.string.identity_notice_identity'))).fontSize(M.typeBody).lineHeight(M.lineBody)
            .fontColor($r('app.color.text_secondary')).width('100%')
          Text(this.text($r('app.string.identity_notice_storage'))).fontSize(M.typeBody).lineHeight(M.lineBody)
            .fontColor($r('app.color.text_secondary')).width('100%')
          Text(this.text($r('app.string.identity_notice_sign_out'))).fontSize(M.typeBody).lineHeight(M.lineBody)
            .fontColor($r('app.color.text_secondary')).width('100%')
        }.width(this.contentWidth()).alignItems(HorizontalAlign.Start).padding({ top: M.spaceLg, bottom: M.spaceSection })
      }.width('100%').layoutWeight(1).align(Alignment.Top)
    }.width('100%').height('100%')
  }
  @Builder private signIn() {
    Column() {
      if (this.canGoBack) {
        PageHeader({ title: this.text($r('app.string.identity_login_title')), level: 2, backVisible: true,
          backId: 'identity-login-back', onBack: this.onBack })
      } else Blank().height(M.desktopHeaderHeight).layoutWeight(0)
      Scroll() {
        Column({ space: M.spaceXl }) {
          AppBrand({ iconSize: M.touchSize, textSize: M.pageTitle })
          if (this.identity.entry === 'restoring') {
            Row({ space: M.spaceMd }) {
              LoadingProgress().width(M.iconAction).height(M.iconAction)
              Text(this.text($r('app.string.identity_restoring'))).fontSize(M.typeBody).fontColor($r('app.color.text_secondary'))
            }.width('100%').constraintSize({ minHeight: M.touchSize })
          } else {
            Text(this.text(this.canGoBack ? $r('app.string.identity_login_again') : $r('app.string.identity_welcome')))
              .fontSize(M.typeHeading).lineHeight(M.lineHeading).fontColor($r('app.color.text_primary')).width('100%')
            FormAction({ actionId: 'huawei-sign-in', label: this.text($r('app.string.identity_sign_in')), primary: true, fullWidth: true,
              busy: this.busy(), available: !this.busy(), onAction: () => { AppIdentityRuntime.signIn().catch(() => {}); } }).width('100%')
            if (this.failure()) FormFeedback({ message: this.failure(), error: true })
            FormAction({ actionId: 'identity-login-privacy', label: this.text($r('app.string.identity_notice_title')), quiet: true,
              onAction: () => this.onNotice(true) }).alignSelf(ItemAlign.Center)
          }
        }.id('identity-login-content').width(this.contentWidth()).padding({ top: M.spaceSection, bottom: M.spaceSection })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Center).scrollBar(BarState.Auto)
      Blank().height(M.desktopHeaderHeight).layoutWeight(0)
    }.width('100%').height('100%')
  }
  build() {
    Stack() {
      if (this.noticeOpen) this.privacy(); else this.signIn();
    }.id('identity-login-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
