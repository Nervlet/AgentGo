import { localized } from '../../../shared/i18n/Localization';
import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { StatusChip } from '../../../shared/components/StatusChip';
import { IconButton } from '../../../shared/components/IconButton';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { AgentAccountInfo } from '../../../core/agent/AgentAccount';
import { AgentAccountRuntime } from '../../../core/agent/AgentAccountRuntime';
import { ApplicationConfiguration } from '../../../core/application/ApplicationConfiguration';
import { CodexLoginState } from '../../../core/agent/oauth/CodexOAuth';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { EditorStatus } from '../../../shared/model/EditorStatus';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { codexLoginPending, codexLoginLabel, sameCodexHosts, availableCodexHostIds, officialCodexVerificationUri } from '../model/CodexAccountEditor';

/** Polling belongs to the runtime, so switching apps or pages preserves the login. */
interface CodexHostsDraft { selectedHosts: string[]; savedHosts: string[]; }

@Component
export struct CodexAccountPanel {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private loginLabel(): string { this.appLanguageRevision; return codexLoginLabel(this.login); }
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

  @Prop @Watch('flowChanged') publicApi: boolean = false;
  @Prop @Watch('accountsChanged') accounts: AgentAccountInfo[] = [];
  @Prop hosts: HostProfile[] = [];
  onChanged: () => void = (): void => {};
  onDeleted: (id: string) => void = (_id: string): void => {};
  onEditorState: (status: EditorStatus) => void = (_status: EditorStatus): void => {};
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  @State private login: CodexLoginState = { status: 'idle', verificationUri: '', userCode: '', expiresAt: 0, message: '', accountId: '' };
  @State @Watch('reportEditorState') private selectedHosts: string[] = [];
  @State @Watch('reportEditorState') private busy: boolean = false;
  @State private externalChanged: boolean = false;
  @State private error: string = '';
  @State private notice: string = '';
  @State private loggingOut: boolean = false;
  @State private helpExpanded: boolean = false;
  private scroller: Scroller = new Scroller();
  @State private now: number = Date.now();
  private active: boolean = true;
  private restoringDraft: boolean = false;
  private accountId: string = '';
  private savedHosts: string[] = [];
  private stopWatching: (() => void) | undefined = undefined;
  private timer: number = -1;

  aboutToAppear(): void {
    this.active = true;
    this.accountsChanged();
    this.flowChanged();
  }
  private flowChanged(): void {
    this.keepDraft(); this.stopWatching?.(); this.stopTimer(); this.accountId = ''; this.accountsChanged();
    this.observeLogin(this.publicApi ? AgentAccountRuntime.chatGptLoginStatus() : AgentAccountRuntime.codexLoginStatus());
    const listener = (state: CodexLoginState): void => this.observeLogin(state);
    this.stopWatching = this.publicApi ? AgentAccountRuntime.subscribeChatGptLogin(listener) : AgentAccountRuntime.subscribeCodexLogin(listener);
  }
  aboutToDisappear(): void {
    this.keepDraft(); SettingsDrafts.flush(); this.active = false; this.stopWatching?.(); this.stopWatching = undefined;
    this.stopTimer(); this.onEditorState({ dirty: false, busy: false });
  }
  private account(): AgentAccountInfo | undefined {
    return this.accounts.find((item: AgentAccountInfo): boolean => item.provider === (this.publicApi ? 'openai' : 'openai-codex') && item.authType === 'oauth');
  }
  private availableHosts(): HostProfile[] { return this.hosts.filter((host: HostProfile): boolean => !host.removed); }
  private dirty(): boolean { return !!this.accountId && !sameCodexHosts(this.savedHosts, this.selectedHosts); }
  private draftKey(): string { return 'oauth-hosts/draft/' + this.accountId; }
  private keepDraft(): void {
    if (!this.active || !this.accountId || this.busy || this.restoringDraft) return;
    if (this.dirty()) SettingsDrafts.put(this.draftKey(), JSON.stringify({ selectedHosts: this.selectedHosts, savedHosts: this.savedHosts } as CodexHostsDraft));
    else SettingsDrafts.remove(this.draftKey());
  }
  private reportEditorState(): void { if (this.active) { this.keepDraft(); this.onEditorState({ dirty: this.dirty(), busy: this.busy }); } }
  private accountsChanged(): void {
    const account = this.account();
    const ids = account?.oauth?.allowedHostIds ?? [];
    if (this.accountId !== (account?.id ?? '')) {
      this.restoringDraft = true; this.accountId = account?.id ?? ''; this.savedHosts = ids.slice(); this.selectedHosts = ids.slice();
      this.externalChanged = false; this.loggingOut = false;
      const draft = SettingsDrafts.read<CodexHostsDraft>(this.draftKey());
      if (draft) { this.savedHosts = draft.savedHosts; this.selectedHosts = draft.selectedHosts; this.externalChanged = !sameCodexHosts(ids, this.savedHosts); }
      this.restoringDraft = false;
    } else if (!sameCodexHosts(ids, this.savedHosts)) {
      if (this.dirty()) this.externalChanged = true;
      else { this.savedHosts = ids.slice(); this.selectedHosts = ids.slice(); this.externalChanged = false; }
    }
    this.reportEditorState();
  }
  private discardChanges(): void {
    this.restoringDraft = true; SettingsDrafts.remove(this.draftKey());
    this.savedHosts = (this.account()?.oauth?.allowedHostIds ?? []).slice();
    this.selectedHosts = this.savedHosts.slice(); this.externalChanged = false; this.error = ''; this.notice = '';
    this.restoringDraft = false; this.reportEditorState();
  }
  private stopTimer(): void { if (this.timer >= 0) { clearInterval(this.timer); this.timer = -1; } }
  private observeLogin(state: CodexLoginState): void {
    if (!this.active) return;
    this.login = state; this.now = Date.now();
    if (codexLoginPending(state) && this.timer < 0) {
      this.timer = setInterval((): void => { this.now = Date.now(); }, 15000);
    } else if (!codexLoginPending(state)) this.stopTimer();
  }
  private codeAvailable(): boolean {
    return this.login.status === 'pending' && !!this.login.userCode && this.login.expiresAt > Date.now();
  }
  private timeRemaining(): string {
    const minutes = Math.max(0, Math.ceil((this.login.expiresAt - this.now) / 60000));
    return minutes > 0 ? this.localized($r('app.string.settings_verification_expiry'), minutes) : this.localized($r('app.string.settings_verification_code_expired_sign_in_again_302'));
  }
  private async beginLogin(): Promise<void> {
    if (this.busy || codexLoginPending(this.login)) return;
    this.error = ''; this.notice = ''; this.loggingOut = false;
    try { this.observeLogin(this.publicApi ? await AgentAccountRuntime.beginChatGptLogin() : await AgentAccountRuntime.beginCodexLogin());
      if (this.publicApi && this.login.status === 'pending') await this.openBrowser(); }
    catch (_) { if (this.active) this.error = this.localized($r('app.string.settings_cannot_start_sign_in_check_the_network_and_retry_303')); }
  }
  private cancelLogin(): void {
    if (this.publicApi) AgentAccountRuntime.cancelChatGptLogin(); else AgentAccountRuntime.cancelCodexLogin();
    this.observeLogin(this.publicApi ? AgentAccountRuntime.chatGptLoginStatus() : AgentAccountRuntime.codexLoginStatus()); this.notice = '';
  }
  private async copyCode(): Promise<void> {
    if (!this.codeAvailable()) return;
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.login.userCode));
      if (this.active) { this.notice = this.localized($r('app.string.settings_verification_code_copied_304')); this.error = ''; }
    } catch (_) { if (this.active) this.error = this.localized($r('app.string.settings_could_not_copy_try_again_or_enter_the_verification_code_manually_305')); }
  }
  private async openBrowser(): Promise<void> {
    if ((this.publicApi ? this.login.status !== 'pending' : !this.codeAvailable())) return;
    const uri = this.publicApi && this.login.verificationUri.startsWith('https://auth.openai.com/api/accounts/authorize?') ? this.login.verificationUri : officialCodexVerificationUri(this.login.verificationUri);
    if (!uri) { this.error = this.localized($r('app.string.settings_invalid_authorization_url_cancel_and_sign_in_again_306')); return; }
    try { await (this.getUIContext().getHostContext() as common.UIAbilityContext).openLink(uri); }
    catch (_) { if (this.active) this.error = this.localized($r('app.string.settings_could_not_open_the_system_browser_try_again_307')); }
  }
  private toggleHost(host: HostProfile): void {
    if (this.busy || !this.account() || host.removed) return;
    this.selectedHosts = this.selectedHosts.includes(host.id) ? this.selectedHosts.filter((id: string): boolean => id !== host.id) : this.selectedHosts.concat([host.id]);
    this.notice = ''; this.reportEditorState();
  }
  private async saveHosts(): Promise<void> {
    const account = this.account();
    if (!account || this.busy || !this.dirty() || this.externalChanged) return;
    const ids = availableCodexHostIds(this.selectedHosts, this.hosts);
    this.busy = true; this.error = ''; this.notice = ''; this.reportEditorState();
    try {
      const saved = await ApplicationConfiguration.manager().setAccountHosts(account.id, ids, account.updatedAt);
      SettingsDrafts.remove(this.draftKey()); await SettingsDrafts.flush();
      if (!this.active) return;
      this.savedHosts = (saved.oauth?.allowedHostIds ?? []).slice(); this.selectedHosts = this.savedHosts.slice();
      this.externalChanged = false; this.notice = this.savedHosts.length ? this.localized($r('app.string.settings_saved_available_in_sessions_on_the_selected_machines_308')) : this.localized($r('app.string.settings_saved_available_only_in_global_sessions_on_your_phone_309'));
      this.onChanged();
    } catch (_) { if (this.active) this.error = this.localized($r('app.string.settings_could_not_save_machine_authorization_try_again_existing_authoriza_310')); }
    finally { this.busy = false; this.reportEditorState(); }
  }
  private async logout(): Promise<void> {
    const account = this.account();
    if (!account || this.busy || !this.loggingOut) return;
    this.busy = true; this.error = ''; this.notice = ''; this.reportEditorState();
    try {
      await ApplicationConfiguration.manager().removeAccount(account.id, account.updatedAt);
      SettingsDrafts.remove(this.draftKey()); await SettingsDrafts.flush();
      if (!this.active) return;
      this.savedHosts = []; this.selectedHosts = []; this.externalChanged = false; this.loggingOut = false;
      this.notice = this.localized($r('app.string.settings_signed_out_of_chatgpt_311')); this.onDeleted(account.id); this.onChanged();
    } catch (_) { if (this.active) this.error = this.localized($r('app.string.settings_sign_out_incomplete_try_again_312')); }
    finally { this.busy = false; this.reportEditorState(); }
  }
  @Builder private action(label: string, icon: string, id: string, action: () => void, primary: boolean = false) {
    FormAction({ label, icon, actionId: id, primary, available: !this.busy, onAction: action })
  }
  @Builder private chatGptLogin() {
    Column({ space: ComponentMetrics.spaceMd }) {
      Text(this.login.message || this.localized($r('app.string.settings_use_models_included_in_your_chatgpt_plan_through_official_openai__313')))
        .fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody)
        .fontColor(this.login.status === 'error' ? $r('app.color.error_color') : $r('app.color.text_secondary'))
      if (codexLoginPending(this.login)) {
        if (this.login.status === 'pending') this.action(this.localized($r('app.string.settings_return_to_authorization_page_314')), 'link', 'chatgpt-open-browser', () => { this.openBrowser(); }, true)
        else LoadingProgress().width(ComponentMetrics.iconAction).height(ComponentMetrics.iconAction)
        this.action(this.localized($r('app.string.settings_cancel_sign_in_315')), '', 'chatgpt-cancel-login', () => this.cancelLogin())
      } else {
        if (this.accounts.some((item: AgentAccountInfo) => item.provider === 'openai' && item.authType !== 'oauth'))
          Text(this.localized($r('app.string.settings_after_sign_in_this_openai_service_will_use_chatgpt_authorization_316')))
            .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
        this.action(this.localized($r('app.string.settings_continue_with_chatgpt')), 'link', 'chatgpt-begin-login', () => { this.beginLogin(); }, true)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private loginCard() {
    Column({ space: ComponentMetrics.spaceLg }) {
      if (codexLoginPending(this.login)) {
        Row({ space: ComponentMetrics.spaceSm }) {
          LoadingProgress().width(ComponentMetrics.iconInline).height(ComponentMetrics.iconInline)
          Text(this.loginLabel()).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        }
        if (this.login.status === 'pending') {
          Text(this.localized($r('app.string.settings_enter_the_code_on_the_official_page_this_screen_will_update_autom_317')))
            .fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody).fontColor($r('app.color.text_secondary'))
          Row({ space: ComponentMetrics.spaceSm }) {
            Text(this.login.userCode).id('codex-user-code').fontFamily('monospace').fontSize(26).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1)
            IconButton({ buttonId: 'codex-copy-code', icon: 'copy', label: this.localized($r('app.string.settings_copy_code_318')),
              available: this.codeAvailable(), onAction: (): void => { this.copyCode(); } })
          }.padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceXs, top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
            .borderRadius(ComponentMetrics.controlRadius).width('100%').backgroundColor($r('app.color.component_inset'))
          Text(this.timeRemaining()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(ComponentMetrics.spaceSm), cross: LengthMetrics.vp(ComponentMetrics.spaceSm) } }) {
            FormAction({ label: this.localized($r('app.string.settings_open_official_authorization_page_319')), icon: 'link', actionId: 'codex-open-browser', primary: true,
              available: this.codeAvailable(), onAction: (): void => { this.openBrowser(); } })
            this.action(this.localized($r('app.string.settings_cancel_sign_in_315')), '', 'codex-cancel-login', () => this.cancelLogin())
          }
        } else {
          Text(this.login.status === 'completing' ? this.localized($r('app.string.settings_authorization_confirmed_saving_your_account_securely_320')) : this.localized($r('app.string.settings_connecting_to_openai_please_wait_321')))
            .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
          this.action(this.localized($r('app.string.settings_cancel_sign_in_315')), '', 'codex-cancel-login', () => this.cancelLogin())
        }
      } else {
        Text(this.localized($r('app.string.settings_sign_in_with_your_chatgpt_account_no_api_key_required_322')))
          .fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody).fontColor($r('app.color.text_secondary'))
        if (this.login.status !== 'idle' && this.login.status !== 'success') {
          FormFeedback({ error: true, message: this.login.message || codexLoginLabel(this.login) })
        }
        this.action(this.login.status === 'idle' || this.login.status === 'success' ? this.localized($r('app.string.settings_sign_in_to_chatgpt_323')) : this.localized($r('app.string.settings_sign_in_again_324')), 'link', 'codex-begin-login', () => this.beginLogin(), true)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private scopeCheck(checked: boolean, fixed: boolean = false) {
    Row() {
      if (checked) WorkbenchIcon({ name: 'check', iconSize: ComponentMetrics.iconInline, color: this.accentContent })
    }.width(22).height(22).justifyContent(FlexAlign.Center).borderRadius(ComponentMetrics.spaceXs)
      .border({ width: 1, color: checked ? this.accent : $r('app.color.component_border') })
      .backgroundColor(checked ? this.accent : Color.Transparent).opacity(fixed ? 0.4 : 1)
  }
  @Builder private hostRow(host: HostProfile) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: ComponentMetrics.spaceMd }) {
        WorkbenchIcon({ name: 'server', iconSize: ComponentMetrics.iconAction })
        Column({ space: ComponentMetrics.spaceXs }) {
          Text(host.name).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(host.username + '@' + host.hostname).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Row() {
          if (this.selectedHosts.includes(host.id)) {
            WorkbenchIcon({ name: 'check', iconSize: ComponentMetrics.iconInline, color: this.accentContent })
          }
        }.width(22).height(22).justifyContent(FlexAlign.Center).borderRadius(ComponentMetrics.spaceXs)
          .border({ width: 1, color: this.selectedHosts.includes(host.id) ? this.accent : $r('app.color.component_border') })
          .backgroundColor(this.selectedHosts.includes(host.id) ? this.accent : Color.Transparent)
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.rowMinHeight }).padding({ top: ComponentMetrics.spaceMd, bottom: ComponentMetrics.spaceMd })
    }.id('codex-host-' + host.id).width('100%').padding(0).borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent)
      .accessibilityText(host.name + (this.selectedHosts.includes(host.id) ? this.localized($r('app.string.settings_selected_325')) : this.localized($r('app.string.settings_not_selected_326'))))
      .enabled(!this.busy).onClick(() => this.toggleHost(host))
  }
  @Builder private accountCard() {
    // The same state chip the Model Services list shows for this account.
    StatusChip({ label: this.localized($r('app.string.settings_signed_in_to_chatgpt_3')), tone: 'positive' })
    Column({ space: ComponentMetrics.spaceSm }) {
      Text(this.localized($r('app.string.settings_usage_scope_327'))).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text(this.localized($r('app.string.settings_select_remote_machines_allowed_to_use_this_account_then_save_328')))
        .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      Column() {
        Row({ space: ComponentMetrics.spaceMd }) {
          WorkbenchIcon({ name: 'phone', iconSize: ComponentMetrics.iconAction })
          Text(this.localized($r('app.string.settings_global_sessions_on_phone_329'))).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
          this.scopeCheck(true, true)
        }.id('codex-host-phone').width('100%').constraintSize({ minHeight: ComponentMetrics.rowMinHeight })
          .padding({ top: ComponentMetrics.spaceMd, bottom: ComponentMetrics.spaceMd })
          .accessibilityGroup(true).accessibilityText(this.localized($r('app.string.settings_global_sessions_on_phone_329')) + this.localized($r('app.string.settings_selected_325')))
        // Dividers separate rows only; the page section divider closes the list.
        ForEach(this.availableHosts(), (host: HostProfile) => {
          Divider().strokeWidth(0.5).color($r('app.color.component_border'))
          this.hostRow(host)
        }, (host: HostProfile) => host.id)
      }.width('100%')
      if (this.availableHosts().length === 0) {
        Text(this.localized($r('app.string.settings_add_machines_in_ssh_connections_to_authorize_them_here_331')))
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
    if (this.externalChanged) {
      FormFeedback({ error: true, message: this.localized($r('app.string.settings_authorization_changed_elsewhere_your_selection_is_preserved_reloa_332')) })
      this.action(this.localized($r('app.string.settings_reload_authorization_333')), 'refresh', 'codex-reload-hosts', () => this.discardChanges())
    } else if (this.dirty() || (this.busy && !this.loggingOut)) {
      FormAction({ actionId: 'codex-save-hosts', label: this.busy && !this.loggingOut ? this.localized($r('app.string.settings_saving_169')) : this.localized($r('app.string.settings_save_usage_scope_334')), primary: true,
        available: this.dirty() && !this.externalChanged && !this.busy,
        busy: this.busy && !this.loggingOut, onAction: (): void => { this.saveHosts(); } })
    }
  }
  @Builder private help() {
    Column({ space: ComponentMetrics.spaceSm }) {
      FormAction({ label: this.localized($r('app.string.settings_account_authorization_335')), quiet: true, icon: this.helpExpanded ? 'chevron-down' : 'chevron-right',
        actionId: 'codex-account-help', onAction: (): void => { this.helpExpanded = !this.helpExpanded; } })
      if (this.helpExpanded) {
        Text(this.localized($r('app.string.settings_available_models_and_quota_depend_on_your_chatgpt_account_credent_336')))
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private logoutActions() {
    Column({ space: ComponentMetrics.spaceMd }) {
      FormAction({ label: this.localized($r('app.string.settings_sign_out_of_chatgpt_337')), actionId: 'codex-logout', destructive: true,
        available: !this.busy, onAction: (): void => { this.loggingOut = !this.loggingOut; } })
      if (this.loggingOut) {
        Column({ space: ComponentMetrics.spaceSm }) {
          Text(this.localized($r('app.string.settings_remove_this_authorization_from_agentgo_remote_tasks_already_start_338')))
            .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
          Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(ComponentMetrics.spaceSm), cross: LengthMetrics.vp(ComponentMetrics.spaceSm) } }) {
            this.action(this.localized($r('app.string.settings_cancel_180')), '', 'codex-keep-account', () => { this.loggingOut = false; })
            FormAction({ label: this.busy ? this.localized($r('app.string.settings_signing_out_339')) : this.localized($r('app.string.settings_confirm_sign_out_340')), actionId: 'codex-confirm-logout', destructive: true,
              available: !this.busy, busy: this.busy, onAction: (): void => { this.logout(); } })
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: ComponentMetrics.spaceLg })
      .border({ width: { top: 0.5 }, color: $r('app.color.component_border') })
  }
  build() {
    Scroll(this.scroller) {
      Column({ space: ComponentMetrics.spaceXl }) {
        if (this.publicApi && (!this.account() || codexLoginPending(this.login) || this.login.status === 'error')) this.chatGptLogin()
        else if (this.account()) this.accountCard()
        else this.loginCard()
        if (this.publicApi && this.account() && !codexLoginPending(this.login) && this.login.status !== 'error') this.action(this.localized($r('app.string.settings_authorize_again_341')), 'refresh', 'chatgpt-reauthorize', () => { this.beginLogin(); })
        if (this.error) FormFeedback({ message: this.error, error: true }).id('codex-error')
        if (this.notice) FormFeedback({ message: this.notice }).id('codex-notice')
        Divider().strokeWidth(0.5).color($r('app.color.component_border'))
        this.help()
        if (this.account()) this.logoutActions()
      }.width('100%')
        .padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset,
          top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSection }).alignItems(HorizontalAlign.Start)
    }.id('codex-account-panel').width('100%').height('100%').align(Alignment.TopStart)
  }
}
