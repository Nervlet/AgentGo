import { common } from '@kit.AbilityKit';
import { MembershipRuntime } from '../../../app/MembershipRuntime';
import { MembershipView, MembershipPlan } from '../../../core/membership/MembershipModels';
import { ComponentMetrics as M } from '../../../shared/model/ComponentMetrics';
import { AppBrand } from '../../../shared/components/AppBrand';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { SettingsHeader } from './SettingsHeader';

const PREVIEW_PLANS: MembershipPlan[] = [
  { id: 'month', productId: '', type: 3, name: '单月会员', price: '¥10', period: '1 个月', renewal: '到期不自动续费', available: false },
  { id: 'monthly', productId: '', type: 2, name: '连续包月', price: '¥8', period: '每月', renewal: '每月自动续费，可随时取消', available: false },
  { id: 'annual', productId: '', type: 2, name: '连续包年', price: '¥60', period: '每年', renewal: '相当于 ¥5/月，每年自动续费，可随时取消', available: false }
];

@Component
export struct MembershipPage {
  @Prop rootBackVisible: boolean = true;
  onClose: () => void = (): void => {};
  @StorageLink('appAccentColor') accentColor: ResourceColor = $r('app.color.accent_color');
  @State view: MembershipView = { configured: false, signedIn: false, busy: false, action: '', error: '', notice: '', userId: '', plans: [] };
  @State selected: string = 'annual';
  @State consent: boolean = false;
  private unsubscribe?: () => void;
  private scroller: Scroller = new Scroller();
  aboutToAppear(): void {
    this.unsubscribe = MembershipRuntime.manager().subscribe((view: MembershipView): void => { this.view = view; });
    MembershipRuntime.manager().open().catch(() => {});
  }
  aboutToDisappear(): void { this.unsubscribe?.(); this.unsubscribe = undefined; }
  private plans(): MembershipPlan[] { return this.view.plans.length > 0 ? this.view.plans : PREVIEW_PLANS; }
  private selectedPlan(): MembershipPlan { return this.plans().find((plan: MembershipPlan): boolean => plan.id === this.selected) ?? this.plans()[0]; }
  private title(): string {
    if (!this.view.configured) return '会员服务即将开放';
    if (!this.view.signedIn) return '登录后开启 7 天免费试用';
    if (this.view.entitlement?.active && Date.now() < this.view.entitlement.expiresAt) return this.view.entitlement.source === 'trial' ? '正在免费试用' : 'AgentGo 会员';
    if (this.view.entitlement?.trialAvailable) return '7 天免费试用待领取';
    if (!this.view.entitlement) return this.view.busy ? '正在核验会员状态' : '会员状态暂未同步';
    if (Date.now() >= this.view.entitlement.expiresAt) return '会员已到期';
    return '会员状态待刷新';
  }
  private expiry(): string {
    const value = this.view.entitlement;
    if (!value || !value.active) return '试用到期不会自动扣费';
    const date = new Date(value.expiresAt);
    return date.getFullYear() + ' 年 ' + (date.getMonth() + 1) + ' 月 ' + date.getDate() + ' 日到期' +
      (value.source === 'paid' && value.autoRenew ? ' · 已开启自动续费' : '');
  }
  private async openLegal(privacy: boolean): Promise<void> {
    const config = MembershipRuntime.settings(); const url = privacy ? config.privacyUrl : config.termsUrl;
    if (!url.startsWith('https://')) return;
    try { await (this.getUIContext().getHostContext() as common.UIAbilityContext).openLink(url); }
    catch (_) { this.getUIContext().getPromptAction().showToast({ message: '暂时无法打开链接' }); }
  }
  private canBuy(): boolean {
    return this.view.configured && this.view.signedIn && !this.view.busy && this.consent && this.selectedPlan().available &&
      !(this.view.entitlement?.active && this.view.entitlement.source === 'paid');
  }
  @Builder private caption(text: string) {
    Text(text).fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary')).width('100%')
  }
  @Builder private account() {
    Column({ space: M.spaceMd }) {
      AppBrand({ iconSize: M.iconAction, textSize: M.typeLabel })
      if (MembershipRuntime.settings().sandboxOnly) {
        this.caption('沙盒联调版本 · 仅允许测试购买，依赖临时测试服务')
      }
      Text(this.title()).fontSize(M.typeHeading).lineHeight(M.lineHeading).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary')).width('100%')
      this.caption(this.expiry())
      if (this.view.signedIn) {
        this.caption('华为账号已登录 · ' + this.view.userId.slice(-6))
      }
      if (!this.view.configured) {
        this.caption('账号与支付服务配置完成后开放。当前版本的使用方式保持不变。')
      } else if (!this.view.signedIn) {
        this.legal()
        Button('华为账号登录', { type: ButtonType.Normal }).id('membership-login').width('100%')
          .constraintSize({ minHeight: M.touchSize }).borderRadius(M.controlRadius).backgroundColor(this.accentColor)
          .fontColor($r('app.color.accent_content')).fontSize(M.typeBody).enabled(!this.view.busy && this.consent)
          .onClick(() => { MembershipRuntime.manager().login(); })
      } else if (this.view.entitlement?.trialAvailable && !this.view.entitlement?.active) {
        Button('开始 7 天免费试用', { type: ButtonType.Normal }).id('membership-trial').width('100%')
          .constraintSize({ minHeight: M.touchSize }).borderRadius(M.controlRadius).backgroundColor(this.accentColor)
          .fontColor($r('app.color.accent_content')).fontSize(M.typeBody).enabled(!this.view.busy)
          .onClick(() => { MembershipRuntime.manager().trial(); })
      }
    }.width('100%').padding(M.surfaceInset).alignItems(HorizontalAlign.Start).borderRadius(M.surfaceRadius)
      .backgroundColor($r('app.color.component_surface')).border({ width: 0.5, color: $r('app.color.component_border') })
  }
  @Builder private planRow(plan: MembershipPlan) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: M.spaceMd }) {
        WorkbenchIcon({ name: this.selected === plan.id ? 'check' : 'circle', iconSize: M.iconInline,
          color: this.selected === plan.id ? this.accentColor : $r('app.color.text_muted') })
        Column({ space: M.spaceXs }) {
          Text(plan.name).fontSize(M.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text(plan.renewal).fontSize(M.typeCaption).lineHeight(M.lineCaption).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Column({ space: M.spaceXs }) {
          Text(plan.price).fontSize(M.typeHeading).fontColor($r('app.color.text_primary'))
          Text(plan.period).fontSize(M.typeCaption).fontColor($r('app.color.text_muted'))
        }.alignItems(HorizontalAlign.End)
      }.width('100%').padding({ top: M.spaceLg, bottom: M.spaceLg })
    }.width('100%').padding(0).backgroundColor(Color.Transparent).constraintSize({ minHeight: M.touchSize })
      .accessibilityText(plan.name + '，' + plan.price + '，' + plan.renewal + (this.selected === plan.id ? '，已选中' : ''))
      .enabled(!this.view.busy).onClick(() => { this.selected = plan.id; })
  }
  @Builder private legal() {
    Column({ space: M.spaceXs }) {
      Row({ space: M.spaceXs }) {
        Checkbox({ name: 'membership-consent' }).select(this.consent).onChange((value: boolean) => { this.consent = value; })
          .width(M.iconAction).height(M.iconAction).padding(M.spaceMd).constraintSize({ minWidth: M.touchSize, minHeight: M.touchSize })
          .accessibilityText('同意隐私政策与会员服务协议').enabled(this.view.configured && !this.view.busy)
        Text('已阅读并同意隐私政策与会员服务协议').fontSize(M.typeCaption).lineHeight(M.lineCaption)
          .fontColor($r('app.color.text_secondary')).layoutWeight(1)
      }.width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        Button('隐私政策', { type: ButtonType.Normal }).constraintSize({ minHeight: M.touchSize }).fontSize(M.typeCaption)
          .backgroundColor(Color.Transparent).fontColor(this.accentColor).enabled(this.view.configured).onClick(() => this.openLegal(true))
        Button('会员服务协议', { type: ButtonType.Normal }).constraintSize({ minHeight: M.touchSize }).fontSize(M.typeCaption)
          .backgroundColor(Color.Transparent).fontColor(this.accentColor).enabled(this.view.configured).onClick(() => this.openLegal(false))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private actions() {
    if (this.view.signedIn) {
      Flex({ wrap: FlexWrap.Wrap }) {
        Button('恢复购买', { type: ButtonType.Normal }).id('membership-restore').constraintSize({ minHeight: M.touchSize }).fontSize(M.typeBody)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary')).enabled(!this.view.busy).onClick(() => { MembershipRuntime.manager().restore(); })
        Button('管理订阅', { type: ButtonType.Normal }).id('membership-manage').constraintSize({ minHeight: M.touchSize }).fontSize(M.typeBody)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary')).enabled(!this.view.busy).onClick(() => { MembershipRuntime.manager().manage(); })
        Button('刷新状态', { type: ButtonType.Normal }).constraintSize({ minHeight: M.touchSize }).fontSize(M.typeBody)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_primary')).enabled(!this.view.busy).onClick(() => { MembershipRuntime.manager().open(true); })
        Button('退出登录', { type: ButtonType.Normal }).constraintSize({ minHeight: M.touchSize }).fontSize(M.typeBody)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary')).enabled(!this.view.busy).onClick(() => { MembershipRuntime.manager().logout(); })
      }.width('100%')
      this.caption('退出登录不会取消自动续费。取消或调整套餐，请进入“管理订阅”。')
    }
  }
  build() {
    Column() {
      SettingsHeader({ title: '账号与会员', backVisible: this.rootBackVisible, onBack: this.onClose })
      Scroll(this.scroller) {
        Column({ space: M.spaceLg }) {
          this.account()
          Text('选择会员套餐').fontSize(M.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).width('100%')
          this.caption('各套餐享有相同的 AgentGo 功能。模型 API 用量由你配置的服务商单独计费。')
          Column() {
            ForEach(this.plans(), (plan: MembershipPlan) => {
              this.planRow(plan)
              Divider().strokeWidth(0.5).color($r('app.color.component_border'))
            }, (plan: MembershipPlan) => plan.id)
          }.width('100%')
          if (this.view.configured && this.view.signedIn && this.view.entitlement?.source !== 'paid') this.legal()
          if (this.view.entitlement?.active && this.view.entitlement.source === 'trial') {
            this.caption('购买后立即生效，剩余试用天数不叠加。')
          }
          if (this.view.signedIn && !(this.view.entitlement?.trialAvailable && !this.view.entitlement?.active)) {
            Button(this.view.busy ? this.view.action : '开通' + this.selectedPlan().name + ' · ' + this.selectedPlan().price,
              { type: ButtonType.Normal }).id('membership-purchase').width('100%').constraintSize({ minHeight: M.touchSize })
              .borderRadius(M.controlRadius).backgroundColor(this.canBuy() ? this.accentColor : $r('app.color.component_inset'))
              .fontColor(this.canBuy() ? $r('app.color.accent_content') : $r('app.color.text_muted')).fontSize(M.typeBody)
              .enabled(this.canBuy()).onClick(() => { MembershipRuntime.manager().purchase(this.selected); })
          }
          if (this.view.busy) this.caption(this.view.action + '…')
          if (this.view.error) Text(this.view.error).fontSize(M.typeBody).lineHeight(M.lineBody).fontColor($r('app.color.error_color')).width('100%')
          if (this.view.notice) this.caption(this.view.notice)
          this.actions()
        }.width('100%').constraintSize({ maxWidth: M.formMaxWidth }).padding({ left: M.pageInset, right: M.pageInset, bottom: M.spaceXl })
          .alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.id('settings-membership').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
