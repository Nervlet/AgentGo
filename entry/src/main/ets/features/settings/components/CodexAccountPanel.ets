import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';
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
    return minutes > 0 ? '验证码约 ' + minutes + ' 分钟后过期' : '验证码已过期，请重新登录';
  }
  private async beginLogin(): Promise<void> {
    if (this.busy || codexLoginPending(this.login)) return;
    this.error = ''; this.notice = ''; this.loggingOut = false;
    try { this.observeLogin(this.publicApi ? await AgentAccountRuntime.beginChatGptLogin() : await AgentAccountRuntime.beginCodexLogin());
      if (this.publicApi && this.login.status === 'pending') await this.openBrowser(); }
    catch (_) { if (this.active) this.error = '暂时无法开始登录，请检查网络后重试。'; }
  }
  private cancelLogin(): void {
    if (this.publicApi) AgentAccountRuntime.cancelChatGptLogin(); else AgentAccountRuntime.cancelCodexLogin();
    this.observeLogin(this.publicApi ? AgentAccountRuntime.chatGptLoginStatus() : AgentAccountRuntime.codexLoginStatus()); this.notice = '';
  }
  private async copyCode(): Promise<void> {
    if (!this.codeAvailable()) return;
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.login.userCode));
      if (this.active) { this.notice = '验证码已复制'; this.error = ''; }
    } catch (_) { if (this.active) this.error = '复制失败，请重试或手动输入验证码。'; }
  }
  private async openBrowser(): Promise<void> {
    if ((this.publicApi ? this.login.status !== 'pending' : !this.codeAvailable())) return;
    const uri = this.publicApi && this.login.verificationUri.startsWith('https://auth.openai.com/api/accounts/authorize?') ? this.login.verificationUri : officialCodexVerificationUri(this.login.verificationUri);
    if (!uri) { this.error = '授权页面地址无效，请取消后重新登录。'; return; }
    try { await (this.getUIContext().getHostContext() as common.UIAbilityContext).openLink(uri); }
    catch (_) { if (this.active) this.error = '无法打开系统浏览器，请重试。'; }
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
      this.externalChanged = false; this.notice = this.savedHosts.length ? '已保存，可在所选机器的会话中使用。' : '已保存，仅手机全局会话可用。';
      this.onChanged();
    } catch (_) { if (this.active) this.error = '机器授权未能保存，请重试。原有授权保持不变。'; }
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
      this.notice = '已退出 ChatGPT'; this.onDeleted(account.id); this.onChanged();
    } catch (_) { if (this.active) this.error = '退出登录未完成，请重试。'; }
    finally { this.busy = false; this.reportEditorState(); }
  }
  @Builder private action(label: string, icon: string, id: string, action: () => void, primary: boolean = false) {
    FormAction({ label, icon, actionId: id, primary, available: !this.busy, onAction: action })
  }
  @Builder private chatGptLogin() {
    Column({ space: ComponentMetrics.spaceMd }) {
      Text(this.login.message || '通过 OpenAI 官方授权使用 ChatGPT 计划中的可用模型。')
        .fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody)
        .fontColor(this.login.status === 'error' ? $r('app.color.error_color') : $r('app.color.text_secondary'))
      if (codexLoginPending(this.login)) {
        if (this.login.status === 'pending') this.action('返回授权页面', 'link', 'chatgpt-open-browser', () => { this.openBrowser(); }, true)
        else LoadingProgress().width(ComponentMetrics.iconAction).height(ComponentMetrics.iconAction)
        this.action('取消登录', '', 'chatgpt-cancel-login', () => this.cancelLogin())
      } else {
        if (this.accounts.some((item: AgentAccountInfo) => item.provider === 'openai' && item.authType !== 'oauth'))
          Text('登录成功后，此 OpenAI 服务会改用 ChatGPT 授权。')
            .fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
        this.action('Continue with ChatGPT', 'link', 'chatgpt-begin-login', () => { this.beginLogin(); }, true)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private loginCard() {
    Column({ space: ComponentMetrics.spaceLg }) {
      if (codexLoginPending(this.login)) {
        Row({ space: ComponentMetrics.spaceSm }) {
          LoadingProgress().width(ComponentMetrics.iconInline).height(ComponentMetrics.iconInline)
          Text(codexLoginLabel(this.login)).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        }
        if (this.login.status === 'pending') {
          Text('在官方页面输入验证码，完成后这里会自动更新。')
            .fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody).fontColor($r('app.color.text_secondary'))
          Row({ space: ComponentMetrics.spaceSm }) {
            Text(this.login.userCode).id('codex-user-code').fontFamily('monospace').fontSize(26).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1)
            Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'copy', iconSize: ComponentMetrics.iconAction }) }
              .id('codex-copy-code').width(ComponentMetrics.touchSize).height(ComponentMetrics.touchSize).backgroundColor(Color.Transparent).borderRadius(ComponentMetrics.controlRadius)
              .accessibilityText('复制验证码').enabled(this.codeAvailable()).onClick(() => this.copyCode())
          }.padding({ left: ComponentMetrics.spaceMd, right: ComponentMetrics.spaceXs, top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSm })
            .borderRadius(ComponentMetrics.controlRadius).width('100%').backgroundColor($r('app.color.component_inset'))
          Text(this.timeRemaining()).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(ComponentMetrics.spaceSm), cross: LengthMetrics.vp(ComponentMetrics.spaceSm) } }) {
            FormAction({ label: '打开官方授权页', icon: 'link', actionId: 'codex-open-browser', primary: true,
              available: this.codeAvailable(), onAction: (): void => { this.openBrowser(); } })
            this.action('取消登录', '', 'codex-cancel-login', () => this.cancelLogin())
          }
        } else {
          Text(this.login.status === 'completing' ? '授权已确认，正在安全保存账号。' : '正在连接 OpenAI，请稍候。')
            .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
          this.action('取消登录', '', 'codex-cancel-login', () => this.cancelLogin())
        }
      } else {
        Text('使用 ChatGPT 账号登录，无需 API Key。')
          .fontSize(ComponentMetrics.typeBody).lineHeight(ComponentMetrics.lineBody).fontColor($r('app.color.text_secondary'))
        if (this.login.status !== 'idle' && this.login.status !== 'success') {
          FormFeedback({ error: true, message: this.login.message || codexLoginLabel(this.login) })
        }
        this.action(this.login.status === 'idle' || this.login.status === 'success' ? '登录 ChatGPT' : '重新登录', 'link', 'codex-begin-login', () => this.beginLogin(), true)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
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
          if (this.selectedHosts.includes(host.id)) WorkbenchIcon({ name: 'check', iconSize: ComponentMetrics.iconInline, color: this.accentContent })
        }.width(22).height(22).justifyContent(FlexAlign.Center).borderRadius(ComponentMetrics.spaceXs)
          .border({ width: 1, color: this.selectedHosts.includes(host.id) ? this.accent : $r('app.color.component_border') })
          .backgroundColor(this.selectedHosts.includes(host.id) ? this.accent : Color.Transparent)
      }.width('100%').constraintSize({ minHeight: ComponentMetrics.rowMinHeight }).padding({ top: ComponentMetrics.spaceMd, bottom: ComponentMetrics.spaceMd })
    }.id('codex-host-' + host.id).width('100%').padding(0).borderRadius(ComponentMetrics.controlRadius).backgroundColor(Color.Transparent)
      .accessibilityText(host.name + (this.selectedHosts.includes(host.id) ? '，已选择' : '，未选择'))
      .enabled(!this.busy).onClick(() => this.toggleHost(host))
    Divider().strokeWidth(0.5).color($r('app.color.component_border'))
  }
  @Builder private accountCard() {
    FormFeedback({ message: '已登录 ChatGPT' })
    Column({ space: ComponentMetrics.spaceSm }) {
      Text('使用范围').fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text('勾选允许使用此账号的远程机器，修改后保存。')
        .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      Column() {
        Row({ space: ComponentMetrics.spaceMd }) {
          WorkbenchIcon({ name: 'phone', iconSize: ComponentMetrics.iconAction })
          Text('手机全局会话').fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).layoutWeight(1)
          Text('已可用').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
        }.width('100%').constraintSize({ minHeight: ComponentMetrics.rowMinHeight })
        Divider().strokeWidth(0.5).color($r('app.color.component_border'))
        ForEach(this.availableHosts(), (host: HostProfile) => { this.hostRow(host) }, (host: HostProfile) => host.id)
      }.width('100%')
      if (this.availableHosts().length === 0) {
        Text('在「SSH 连接」中添加机器后，可在此授权。')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
    if (this.externalChanged) {
      FormFeedback({ error: true, message: '授权已在其他位置更改。当前选择已保留，请重新载入后再修改。' })
      this.action('重新载入授权', 'refresh', 'codex-reload-hosts', () => this.discardChanges())
    } else {
      FormAction({ actionId: 'codex-save-hosts', label: this.busy && !this.loggingOut ? '正在保存' : '保存使用范围', primary: true,
        available: this.dirty() && !this.externalChanged && !this.busy,
        busy: this.busy && !this.loggingOut, onAction: (): void => { this.saveHosts(); } })
    }
  }
  @Builder private help() {
    Column({ space: ComponentMetrics.spaceSm }) {
      FormAction({ label: '账号授权说明', quiet: true, icon: this.helpExpanded ? 'chevron-down' : 'chevron-right',
        actionId: 'codex-account-help', onAction: (): void => { this.helpExpanded = !this.helpExpanded; } })
      if (this.helpExpanded) {
        Text('可用模型与额度由 ChatGPT 账号决定。凭据加密保存在手机，使用远端会话时经 SSH 交给获准机器。新增机器默认不授权。')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private logoutActions() {
    FormAction({ label: '退出 ChatGPT 登录', actionId: 'codex-logout', quiet: true, destructive: true,
      available: !this.busy, onAction: (): void => { this.loggingOut = !this.loggingOut; } })
    if (this.loggingOut) {
      Column({ space: ComponentMetrics.spaceSm }) {
        Text('从 AgentGo 移除此授权；已启动的远端任务可能继续运行。')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(ComponentMetrics.spaceSm), cross: LengthMetrics.vp(ComponentMetrics.spaceSm) } }) {
          this.action('取消', '', 'codex-keep-account', () => { this.loggingOut = false; })
          FormAction({ label: this.busy ? '正在退出' : '确认退出', actionId: 'codex-confirm-logout', destructive: true,
            available: !this.busy, busy: this.busy, onAction: (): void => { this.logout(); } })
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
    }
  }
  build() {
    Scroll(this.scroller) {
      Column({ space: ComponentMetrics.spaceXl }) {
        if (this.publicApi && (!this.account() || codexLoginPending(this.login) || this.login.status === 'error')) this.chatGptLogin()
        else if (this.account()) this.accountCard()
        else this.loginCard()
        if (this.publicApi && this.account() && !codexLoginPending(this.login) && this.login.status !== 'error') this.action('重新授权', 'refresh', 'chatgpt-reauthorize', () => { this.beginLogin(); })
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
