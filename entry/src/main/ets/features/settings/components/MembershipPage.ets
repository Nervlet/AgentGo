import { intl } from '@kit.LocalizationKit';
import { localized, localizationLocale } from '../../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { MembershipRuntime } from '../../../app/MembershipRuntime';
import { membershipPlans } from '../../../core/membership/MembershipReceipts';
import { MembershipView, MembershipPlan } from '../../../core/membership/MembershipModels';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { AppBrand } from '../../../shared/components/AppBrand';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { SettingsHeader } from './SettingsHeader';

function previewPlans(): MembershipPlan[] { return [
  { id: 'month', productId: '', type: 3, name: localized($r('app.string.settings_one_month_membership_548')), price: '¥10', period: localized($r('app.string.settings_1_month_549')), renewal: localized($r('app.string.settings_does_not_renew_automatically_550')), available: false },
  { id: 'monthly', productId: '', type: 2, name: localized($r('app.string.settings_monthly_subscription_551')), price: '¥8', period: localized($r('app.string.settings_monthly_552')), renewal: localized($r('app.string.settings_renews_monthly_cancel_anytime_553')), available: false },
  { id: 'annual', productId: '', type: 2, name: localized($r('app.string.settings_annual_subscription_554')), price: '¥60', period: localized($r('app.string.settings_yearly_555')), renewal: localized($r('app.string.settings_equivalent_to_5_month_renews_annually_cancel_anytime_556')), available: false }
]; }

@Component
export struct MembershipPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop rootBackVisible: boolean = true;
  onClose: () => void = (): void => {};
  @StorageLink('appAccentColor') accentColor: ResourceColor = $r('app.color.accent_color');
  @State view: MembershipView = { configured: false, purchaseConfigured: false, busy: false, action: '', error: '', notice: '', plans: [] };
  @State selected: string = 'annual';
  @State consent: boolean = false;
  private unsubscribe?: () => void;
  private scroller: Scroller = new Scroller();
  aboutToAppear(): void {
    this.unsubscribe = MembershipRuntime.manager().subscribe((view: MembershipView): void => { this.view = view; });
    MembershipRuntime.manager().open().catch(() => {});
  }
  aboutToDisappear(): void { this.unsubscribe?.(); this.unsubscribe = undefined; }
  private plans(): MembershipPlan[] {
    this.appLanguageRevision;
    if (this.view.plans.length === 0) return previewPlans();
    const labels = membershipPlans(MembershipRuntime.settings());
    return this.view.plans.map((plan: MembershipPlan): MembershipPlan => {
      const label = labels.find((item: MembershipPlan): boolean => item.id === plan.id) ?? plan;
      return { id: plan.id, productId: plan.productId, type: plan.type, available: plan.available,
        name: label.name, period: label.period, price: plan.available ? plan.price : label.price,
        renewal: plan.type === 3 || !plan.available ? label.renewal :
          this.localized($r('app.string.settings_renewal_price'), label.period, plan.price) };
    });
  }
  private planLabel(id: string): MembershipPlan { this.appLanguageRevision; return this.plans().find((plan: MembershipPlan): boolean => plan.id === id) ?? this.plans()[0]; }
  private selectedPlan(): MembershipPlan { return this.plans().find((plan: MembershipPlan): boolean => plan.id === this.selected) ?? this.plans()[0]; }
  private title(): string {
    if (!this.view.configured) return this.localized($r('app.string.settings_free_during_beta_557'));
    if (this.view.entitlement?.active && Date.now() < this.view.entitlement.expiresAt) return this.view.entitlement.source === 'trial' ? this.localized($r('app.string.settings_free_trial_active_558')) : this.localized($r('app.string.settings_agentgo_membership_559'));
    if (this.view.entitlement?.trialAvailable) return this.localized($r('app.string.settings_claim_your_7_day_trial_on_this_device_560'));
    if (!this.view.entitlement) return this.view.busy ? this.localized($r('app.string.settings_verifying_membership_561')) : this.localized($r('app.string.settings_membership_status_not_synced_562'));
    if (Date.now() >= this.view.entitlement.expiresAt) return this.localized($r('app.string.settings_membership_expired_563'));
    return this.localized($r('app.string.settings_refresh_membership_status_564'));
  }
  private expiry(): string {
    if (!this.view.configured) return this.localized($r('app.string.settings_this_version_has_no_usage_time_limit_565'));
    const value = this.view.entitlement;
    if (!value || !value.active) return this.localized($r('app.string.settings_no_automatic_charge_when_the_device_trial_ends_566'));
    const date = new Date(value.expiresAt);
    return this.localized($r('app.string.settings_membership_expiry'), new intl.DateTimeFormat(localizationLocale(), { year: 'numeric', month: 'short', day: 'numeric' }).format(date), value.source === 'paid' && value.autoRenew ? this.localized($r('app.string.settings_auto_renewal_enabled_570')) : '');
  }
  private async openLegal(privacy: boolean): Promise<void> {
    const config = MembershipRuntime.settings(); const url = privacy ? config.privacyUrl : config.termsUrl;
    if (!url.startsWith('https://')) return;
    try { await (this.getUIContext().getHostContext() as common.UIAbilityContext).openLink(url); }
    catch (_) { this.getUIContext().getPromptAction().showToast({ message: this.localized($r('app.string.settings_cannot_open_the_link_right_now_571')) }); }
  }
  private canBuy(): boolean {
    return this.view.configured && this.view.purchaseConfigured && !this.view.busy &&
      (MembershipRuntime.settings().sandboxOnly === true || this.consent) && this.selectedPlan().available &&
      !(this.view.entitlement?.active && this.view.entitlement.source === 'paid');
  }
  @Builder private caption(text: string) {
    Text(text).fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
  }
  @Builder private account() {
    Column({ space: M.spaceMd }) {
      AppBrand({ iconSize: M.iconAction, textSize: M.typeLabel })
      if (this.view.configured && MembershipRuntime.settings().sandboxOnly) {
        this.caption(this.localized($r('app.string.settings_sandbox_build_test_purchases_only_572')))
        if (!this.view.purchaseConfigured) this.caption(this.localized($r('app.string.settings_test_the_on_device_trial_test_purchases_open_when_sandbox_product_573')))
      }
      Text(this.title()).fontSize(M.typeHeading).lineHeight(M.lineHeading).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      Text(this.expiry()).fontSize(M.typeCaption).lineHeight(M.lineCaption)
        .fontColor($r('app.color.text_secondary')).width('100%')
      if (!this.view.configured) {
        this.caption(this.localized($r('app.string.settings_membership_purchases_are_not_open_yet_574')))
      } else if (this.view.entitlement?.trialAvailable && !this.view.entitlement?.active) {
        this.caption(this.localized($r('app.string.settings_trial_records_are_stored_on_this_device_and_do_not_sync_with_your_575')))
        Button(this.localized($r('app.string.settings_start_7_day_free_trial_576')), { type: ButtonType.Normal }).id('membership-trial').width('100%')
          .constraintSize({ minHeight: M.touchSize }).borderRadius(M.controlRadius).backgroundColor(this.accentColor)
          .fontColor($r('app.color.accent_content')).fontSize(M.typeBody).enabled(!this.view.busy)
          .onClick(() => { MembershipRuntime.manager().trial(); })
      }
    }.width('100%').padding({ bottom: M.spaceXl }).alignItems(HorizontalAlign.Start)
      .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
  }
  @Builder private planRow(plan: MembershipPlan) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: M.spaceMd }) {
        WorkbenchIcon({ name: this.selected === plan.id ? 'check' : 'circle', iconSize: M.iconInline,
          color: this.selected === plan.id ? this.accentColor : $r('app.color.text_muted') })
        Column({ space: M.spaceXs }) {
          Text(this.planLabel(plan.id).name).fontSize(M.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text(this.planLabel(plan.id).renewal).fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Column({ space: M.spaceXs }) {
          Text(this.planLabel(plan.id).price).fontSize(M.typeHeading).fontColor($r('app.color.text_primary'))
          Text(this.planLabel(plan.id).period).fontSize(M.typeCaption).fontColor($r('app.color.text_secondary'))
        }.alignItems(HorizontalAlign.End)
      }.width('100%').padding({ top: M.spaceLg, bottom: M.spaceLg })
    }.width('100%').padding(0).backgroundColor(Color.Transparent).constraintSize({ minHeight: M.touchSize })
      .accessibilityText(this.planLabel(plan.id).name + '，' + this.planLabel(plan.id).price + '，' + this.planLabel(plan.id).renewal + (this.selected === plan.id ? this.localized($r('app.string.settings_selected_577')) : ''))
      .enabled(!this.view.busy).onClick(() => { this.selected = plan.id; })
  }
  @Builder private legal() {
    Column({ space: M.spaceXs }) {
      Row({ space: M.spaceXs }) {
        Checkbox({ name: 'membership-consent' }).select(this.consent).onChange((value: boolean) => { this.consent = value; })
          .width(M.iconAction).height(M.iconAction).padding(M.spaceMd).constraintSize({ minWidth: M.touchSize, minHeight: M.touchSize })
          .accessibilityText(this.localized($r('app.string.settings_agree_to_the_privacy_policy_and_membership_agreement_578'))).enabled(this.view.configured && !this.view.busy)
        Text(this.localized($r('app.string.settings_i_have_read_and_agree_to_the_privacy_policy_and_membership_agreem_579'))).fontSize(M.typeCaption).lineHeight(M.lineCaption)
          .fontColor($r('app.color.text_secondary')).layoutWeight(1)
      }.width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        Button(this.localized($r('app.string.settings_privacy_policy_580')), { type: ButtonType.Normal }).constraintSize({ minHeight: M.touchSize }).fontSize(M.typeCaption)
          .backgroundColor(Color.Transparent).fontColor(this.accentColor).enabled(this.view.configured).onClick(() => this.openLegal(true))
        Button(this.localized($r('app.string.settings_membership_agreement_581')), { type: ButtonType.Normal }).constraintSize({ minHeight: M.touchSize }).fontSize(M.typeCaption)
          .backgroundColor(Color.Transparent).fontColor(this.accentColor).enabled(this.view.configured).onClick(() => this.openLegal(false))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private actions() {
    if (this.view.configured) {
      Flex({ wrap: FlexWrap.Wrap }) {
        Button(this.localized($r('app.string.settings_restore_purchases_582')), { type: ButtonType.Normal }).id('membership-restore').constraintSize({ minHeight: M.touchSize }).fontSize(M.typeBody)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary')).enabled(!this.view.busy).onClick(() => { MembershipRuntime.manager().restore(); })
        Button(this.localized($r('app.string.settings_manage_subscription_583')), { type: ButtonType.Normal }).id('membership-manage').constraintSize({ minHeight: M.touchSize }).fontSize(M.typeBody)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary')).enabled(!this.view.busy).onClick(() => { MembershipRuntime.manager().manage(); })
        Button(this.localized($r('app.string.settings_refresh_status_584')), { type: ButtonType.Normal }).constraintSize({ minHeight: M.touchSize }).fontSize(M.typeBody)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary')).enabled(!this.view.busy).onClick(() => { MembershipRuntime.manager().open(true); })
      }.width('100%')
      this.caption(this.localized($r('app.string.settings_purchases_and_restores_use_the_current_system_huawei_account_to_c_585')))
    }
  }
  build() {
    Column() {
      SettingsHeader({ title: this.localized($r('app.string.settings_account_membership_45')), backVisible: this.rootBackVisible, onBack: this.onClose })
      Scroll(this.scroller) {
        Column({ space: M.spaceLg }) {
          this.account()
          Text(this.localized($r('app.string.settings_membership_plans_586'))).fontSize(M.typeCaption).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_secondary')).width('100%')
          this.caption(this.localized($r('app.string.settings_all_plans_include_the_same_agentgo_features_model_api_usage_is_bi_587')))
          Column() {
            ForEach(this.plans(), (plan: MembershipPlan) => {
              this.planRow(plan)
              Divider().strokeWidth(0.5).color($r('app.color.component_border'))
            }, (plan: MembershipPlan) => plan.id + '|' + plan.price + '|' + plan.renewal)
          }.width('100%')
          if (this.view.configured && this.view.purchaseConfigured && (!this.view.entitlement?.active || this.view.entitlement?.source !== 'paid')) {
            if (MembershipRuntime.settings().sandboxOnly) this.caption(this.localized($r('app.string.settings_sandbox_tests_do_not_charge_real_money_test_subscriptions_renew_a_588')))
            else this.legal()
          }
          if (this.view.entitlement?.active && this.view.entitlement.source === 'trial') {
            this.caption(this.localized($r('app.string.settings_takes_effect_immediately_after_purchase_remaining_trial_days_are__589')))
          }
          if (this.view.configured) {
            Button(this.view.busy ? this.view.action : (!this.view.purchaseConfigured ? this.localized($r('app.string.settings_purchase_setup_incomplete_590')) :
              this.localized($r('app.string.settings_purchase_plan_action'), MembershipRuntime.settings().sandboxOnly ? this.localized($r('app.string.settings_test_591')) : this.localized($r('app.string.settings_subscribe_592')), this.selectedPlan().name, this.selectedPlan().price)),
              { type: ButtonType.Normal }).id('membership-purchase').width('100%').constraintSize({ minHeight: M.touchSize })
              .borderRadius(M.controlRadius).backgroundColor(this.canBuy() ? this.accentColor : $r('app.color.component_inset'))
              .fontColor(this.canBuy() ? $r('app.color.accent_content') : $r('app.color.text_secondary')).fontSize(M.typeBody).fontWeight(FontWeight.Medium)
              .opacity(1).enabled(this.canBuy()).onClick(() => { MembershipRuntime.manager().purchase(this.selected); })
          }
          if (this.view.busy) this.caption(this.view.action + '…')
          if (this.view.error) Text(this.view.error).fontSize(M.typeBody).lineHeight(M.lineBody).fontColor($r('app.color.error_color')).width('100%')
          if (this.view.notice) this.caption(this.view.notice)
          this.actions()
        }.width('100%').padding({ left: M.pageInset, right: M.pageInset, bottom: M.spaceXl })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('settings-membership').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
