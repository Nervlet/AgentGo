import { AppIdentityRuntime } from '../../../core/identity/AppIdentityRuntime';
import { IdentityView, identityFailureText } from '../../../core/identity/HuaweiIdentity';
import { localized } from '../../../shared/i18n/Localization';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';

/** No profile, phone number, ID card, or model-provider credentials are requested. */
@Component
export struct HuaweiSignIn {
  @StorageProp('appIdentity') private identity: IdentityView = { phase: 'checking', failure: '', entry: 'restoring' };
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private text(resource: Resource): string { this.appLanguageRevision; return localized(resource); }
  private failure(): string { this.appLanguageRevision; return identityFailureText(this.identity.failure); }
  private busy(): boolean { return this.identity.phase === 'checking' || this.identity.phase === 'signingIn'; }
  private status(): string {
    return this.text(this.busy() ? $r('app.string.identity_checking') : this.identity.phase === 'signedIn' ?
      $r('app.string.identity_signed_in') : $r('app.string.identity_signed_out'));
  }
  build() {
    Column({ space: M.spaceSm }) {
      Row({ space: M.spaceSm }) {
        Text(this.status()).fontSize(M.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
        if (this.identity.phase === 'signedIn') {
          FormAction({ actionId: 'huawei-sign-out', label: this.text($r('app.string.identity_sign_out')), quiet: true,
            onAction: () => AppIdentityRuntime.signOut() })
        } else {
          FormAction({ actionId: 'huawei-sign-in', label: this.text($r('app.string.identity_sign_in')), quiet: true,
            busy: this.busy(), available: !this.busy(),
            onAction: () => AppIdentityRuntime.requestSignIn() })
        }
      }.width('100%').constraintSize({ minHeight: M.touchSize })
      Text(this.text($r('app.string.identity_privacy_notice'))).fontSize(M.typeCaption)
        .fontColor($r('app.color.text_secondary')).width('100%')
      if (this.failure()) FormFeedback({ message: this.failure(), error: true })
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
