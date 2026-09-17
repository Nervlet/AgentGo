import { LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { AgentAccountInfo } from '../../../core/agent/AgentAccount';
import { AgentAccountRuntime } from '../../../core/agent/AgentAccountRuntime';
import { CodexLoginState } from '../../../core/agent/oauth/CodexOAuth';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { EditorStatus } from '../../../shared/model/EditorStatus';
import { ProviderIcon } from '../../../shared/components/ProviderIcon';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { codexLoginPending, codexLoginLabel, sameCodexHosts, availableCodexHostIds, officialCodexVerificationUri } from '../model/CodexAccountEditor';

/** Polling belongs to the runtime, so switching apps or pages preserves the login. */
@Component
export struct CodexAccountPanel {
  @Prop @Watch('accountsChanged') accounts: AgentAccountInfo[] = [];
  @Prop hosts: HostProfile[] = [];
  @Prop @Watch('discardChanges') discardRequest: number = 0;
  @Prop blocked: boolean = false;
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
  @State private now: number = Date.now();
  private active: boolean = true;
  private accountId: string = '';
  private savedHosts: string[] = [];
  private stopWatching: (() => void) | undefined = undefined;
  private timer: number = -1;

  aboutToAppear(): void {
    this.active = true;
    this.accountsChanged();
    this.observeLogin(AgentAccountRuntime.codexLoginStatus());
    this.stopWatching = AgentAccountRuntime.subscribeCodexLogin((state: CodexLoginState): void => this.observeLogin(state));
  }
  aboutToDisappear(): void {
    this.active = false; this.stopWatching?.(); this.stopWatching = undefined;
    this.stopTimer(); this.onEditorState({ dirty: false, busy: false });
  }
  private account(): AgentAccountInfo | undefined {
    return this.accounts.find((item: AgentAccountInfo): boolean => item.provider === 'openai-codex' && item.authType === 'oauth');
  }
  private availableHosts(): HostProfile[] { return this.hosts.filter((host: HostProfile): boolean => !host.removed); }
  private dirty(): boolean { return !!this.account() && !sameCodexHosts(this.savedHosts, this.selectedHosts); }
  private reportEditorState(): void { if (this.active) this.onEditorState({ dirty: this.dirty(), busy: this.busy }); }
  private accountsChanged(): void {
    const account = this.account();
    const ids = account?.oauth?.allowedHostIds ?? [];
    if (this.accountId !== (account?.id ?? '')) {
      this.accountId = account?.id ?? ''; this.savedHosts = ids.slice(); this.selectedHosts = ids.slice();
      this.externalChanged = false; this.loggingOut = false;
    } else if (!sameCodexHosts(ids, this.savedHosts)) {
      if (this.dirty()) this.externalChanged = true;
      else { this.savedHosts = ids.slice(); this.selectedHosts = ids.slice(); this.externalChanged = false; }
    }
    this.reportEditorState();
  }
  private discardChanges(): void {
    this.savedHosts = (this.account()?.oauth?.allowedHostIds ?? []).slice();
    this.selectedHosts = this.savedHosts.slice(); this.externalChanged = false; this.error = ''; this.notice = '';
    this.reportEditorState();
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
    if (this.busy || this.blocked || codexLoginPending(this.login)) return;
    this.error = ''; this.notice = ''; this.loggingOut = false;
    try { this.observeLogin(await AgentAccountRuntime.beginCodexLogin()); }
    catch (_) { if (this.active) this.error = '暂时无法开始登录，请检查网络后重试。'; }
  }
  private cancelLogin(): void {
    if (this.blocked) return;
    AgentAccountRuntime.cancelCodexLogin(); this.observeLogin(AgentAccountRuntime.codexLoginStatus()); this.notice = '';
  }
  private async copyCode(): Promise<void> {
    if (!this.codeAvailable() || this.blocked) return;
    try {
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.login.userCode));
      if (this.active) { this.notice = '验证码已复制'; this.error = ''; }
    } catch (_) { if (this.active) this.error = '复制失败，请重试或手动输入验证码。'; }
  }
  private async openBrowser(): Promise<void> {
    if (!this.codeAvailable() || this.blocked) return;
    const uri = officialCodexVerificationUri(this.login.verificationUri);
    if (!uri) { this.error = '授权页面地址无效，请取消后重新登录。'; return; }
    try { await (this.getUIContext().getHostContext() as common.UIAbilityContext).openLink(uri); }
    catch (_) { if (this.active) this.error = '无法打开浏览器，请重试，或在浏览器打开 auth.openai.com/codex/device。'; }
  }
  private toggleHost(host: HostProfile): void {
    if (this.busy || this.blocked || !this.account() || host.removed) return;
    this.selectedHosts = this.selectedHosts.includes(host.id) ? this.selectedHosts.filter((id: string): boolean => id !== host.id) : this.selectedHosts.concat([host.id]);
    this.notice = ''; this.reportEditorState();
  }
  private async saveHosts(): Promise<void> {
    const account = this.account();
    if (!account || this.busy || this.blocked || !this.dirty() || this.externalChanged) return;
    const ids = availableCodexHostIds(this.selectedHosts, this.hosts);
    this.busy = true; this.error = ''; this.notice = ''; this.reportEditorState();
    try {
      const saved = await AgentAccountRuntime.setAllowedHosts(account.id, ids);
      if (!this.active) return;
      this.savedHosts = (saved.oauth?.allowedHostIds ?? []).slice(); this.selectedHosts = this.savedHosts.slice();
      this.externalChanged = false; this.notice = this.savedHosts.length ? '已保存，可在所选机器的会话中使用。' : '已保存，仅手机全局会话可用。';
      this.onChanged();
    } catch (_) { if (this.active) this.error = '机器授权未能保存，请重试。原有授权保持不变。'; }
    finally { this.busy = false; this.reportEditorState(); }
  }
  private async logout(): Promise<void> {
    const account = this.account();
    if (!account || this.busy || this.blocked || !this.loggingOut) return;
    this.busy = true; this.error = ''; this.notice = ''; this.reportEditorState();
    try {
      await AgentAccountRuntime.logout(account.id);
      if (!this.active) return;
      this.savedHosts = []; this.selectedHosts = []; this.externalChanged = false; this.loggingOut = false;
      this.notice = '已退出 ChatGPT'; this.onDeleted(account.id); this.onChanged();
    } catch (_) { if (this.active) this.error = '退出登录未完成，请重试。'; }
    finally { this.busy = false; this.reportEditorState(); }
  }
  @Builder private action(label: string, icon: string, id: string, action: () => void, primary: boolean = false) {
    Button({ type: ButtonType.Normal }) {
      ActionLabel({ label, icon, textSize: 13, color: primary ? this.accentContent : $r('app.color.text_primary') })
    }.id(id).height(44).padding({ left: 14, right: 14 }).borderRadius(9)
      .backgroundColor(primary ? this.accent : $r('app.color.raised_background'))
      .enabled(!this.busy && !this.blocked).onClick(action)
  }
  @Builder private loginCard() {
    Column({ space: 12 }) {
      if (codexLoginPending(this.login)) {
        Row({ space: 8 }) {
          LoadingProgress().width(18).height(18)
          Text(codexLoginLabel(this.login)).fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        }
        if (this.login.status === 'pending') {
          Text('在官方页面输入验证码，完成后此处会自动更新。').fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
          Row({ space: 10 }) {
            Text(this.login.userCode).id('codex-user-code').fontFamily('monospace').fontSize(26).fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1)
            Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'copy', iconSize: 19 }) }
              .id('codex-copy-code').width(44).height(44).backgroundColor(Color.Transparent).borderRadius(8)
              .accessibilityText('复制验证码').enabled(this.codeAvailable() && !this.blocked).onClick(() => this.copyCode())
          }.padding({ left: 14, right: 6, top: 6, bottom: 6 }).borderRadius(10).width('100%').backgroundColor($r('app.color.raised_background'))
          Text(this.timeRemaining()).fontSize(11).fontColor($r('app.color.text_muted'))
          Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
            this.action('打开官方授权页', 'link', 'codex-open-browser', () => this.openBrowser(), true)
            this.action('取消登录', 'close', 'codex-cancel-login', () => this.cancelLogin())
          }
        } else {
          Text(this.login.status === 'completing' ? '授权已确认，正在安全保存账号。' : '正在连接 OpenAI，请稍候。')
            .fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
          this.action('取消登录', 'close', 'codex-cancel-login', () => this.cancelLogin())
        }
      } else {
        Text(this.login.status === 'success' ? '登录你的 ChatGPT 账号' : codexLoginLabel(this.login)).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Text((this.login.status !== 'success' ? this.login.message : '') || '使用 ChatGPT 账号授权，无需填写 API Key。可用模型与额度由该账号决定。')
          .fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
        this.action(this.login.status === 'idle' || this.login.status === 'success' ? '登录 ChatGPT' : '重新登录', 'link', 'codex-begin-login', () => this.beginLogin(), true)
      }
    }.width('100%').padding(16).borderRadius(14).backgroundColor($r('app.color.panel_background'))
      .border({ width: 1, color: $r('app.color.divider_color') }).alignItems(HorizontalAlign.Start)
  }
  @Builder private hostRow(host: HostProfile) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 10 }) {
        WorkbenchIcon({ name: 'server', iconSize: 18 })
        Column({ space: 3 }) {
          Text(host.name).fontSize(13).fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(host.username + '@' + host.hostname).fontSize(11).fontColor($r('app.color.text_muted')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Row() {
          if (this.selectedHosts.includes(host.id)) WorkbenchIcon({ name: 'check', iconSize: 15, color: this.accentContent })
        }.width(22).height(22).justifyContent(FlexAlign.Center).borderRadius(6)
          .border({ width: 1, color: this.selectedHosts.includes(host.id) ? this.accent : $r('app.color.divider_color') })
          .backgroundColor(this.selectedHosts.includes(host.id) ? this.accent : Color.Transparent)
      }.width('100%').padding({ left: 12, right: 12, top: 11, bottom: 11 })
    }.id('codex-host-' + host.id).width('100%').padding(0).borderRadius(10).backgroundColor($r('app.color.raised_background'))
      .accessibilityText(host.name + (this.selectedHosts.includes(host.id) ? '，已选择' : '，未选择'))
      .enabled(!this.busy && !this.blocked).onClick(() => this.toggleHost(host))
  }
  @Builder private accountCard() {
    Column({ space: 12 }) {
      Row({ space: 9 }) {
        WorkbenchIcon({ name: 'check', iconSize: 18, color: $r('app.color.success_color') })
        Text('已登录 ChatGPT').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      }
      Row({ space: 9 }) {
        WorkbenchIcon({ name: 'phone', iconSize: 18 })
        Column({ space: 3 }) {
          Text('手机全局会话').fontSize(13).fontColor($r('app.color.text_primary'))
          Text('已可用 · 在会话中选择 OpenAI Codex 模型').fontSize(11).lineHeight(17).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%')
      Divider().color($r('app.color.divider_color'))
      Row() {
        Text('授权给 SSH 机器').fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
        Blank()
        Text(this.selectedHosts.length + ' 台已选').fontSize(11).fontColor($r('app.color.text_muted'))
      }.width('100%')
      Text('仅所选机器可使用此账号。修改后点击保存，新添加的机器默认不授权。')
        .fontSize(11).lineHeight(18).fontColor($r('app.color.text_secondary'))
      ForEach(this.availableHosts(), (host: HostProfile) => { this.hostRow(host) }, (host: HostProfile) => host.id)
      if (this.availableHosts().length === 0) {
        Text('还没有 SSH 机器，可先在“SSH 连接”中添加。').fontSize(12).lineHeight(19).fontColor($r('app.color.text_muted'))
      }
      if (this.externalChanged) {
        Text('机器授权已在其他位置更改。你的选择已保留，请重新载入后再修改。').fontSize(12).lineHeight(19).fontColor($r('app.color.warning_color'))
        this.action('重新载入授权', 'refresh', 'codex-reload-hosts', () => this.discardChanges())
      } else {
        Button(this.busy ? '正在保存…' : '保存机器授权', { type: ButtonType.Normal }).id('codex-save-hosts').height(44)
          .padding({ left: 16, right: 16 }).borderRadius(9).backgroundColor(this.accent).fontColor(this.accentContent).fontSize(13)
          .enabled(this.dirty() && !this.busy && !this.blocked).onClick(() => this.saveHosts())
      }
      Text('授权凭据加密保存在手机；使用远端会话时经 SSH 安全连接交给获准机器。')
        .fontSize(11).lineHeight(18).fontColor($r('app.color.text_muted'))
    }.width('100%').padding(16).borderRadius(14).backgroundColor($r('app.color.panel_background'))
      .border({ width: 1, color: $r('app.color.divider_color') }).alignItems(HorizontalAlign.Start)
    if (this.loggingOut) {
      Column({ space: 8 }) {
        Text('从 AgentGo 移除此授权；已启动的远端任务可能继续运行。').fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
        Row({ space: 8 }) {
          this.action('继续使用', 'check', 'codex-keep-account', () => { this.loggingOut = false; })
          this.action('确认退出', 'exit', 'codex-confirm-logout', () => this.logout())
        }
      }.width('100%').padding(14).borderRadius(12).backgroundColor($r('app.color.panel_background')).alignItems(HorizontalAlign.Start)
    } else {
      Button('退出 ChatGPT 登录', { type: ButtonType.Normal }).id('codex-logout').height(44).padding({ left: 0, right: 12 })
        .backgroundColor(Color.Transparent).fontColor($r('app.color.error_color')).fontSize(12)
        .enabled(!this.busy && !this.blocked).onClick(() => { this.loggingOut = true; })
    }
  }
  build() {
    Scroll() {
      Column({ space: 14 }) {
        Row({ space: 12 }) {
          ProviderIcon({ provider: 'openai-codex', iconSize: 30 })
          Column({ space: 3 }) {
            Text('OpenAI Codex').fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
            Text('ChatGPT 账号授权').fontSize(12).fontColor($r('app.color.text_secondary'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%').padding({ bottom: 2 })
        if (this.account()) this.accountCard()
        else this.loginCard()
        if (this.error) Text(this.error).id('codex-error').fontSize(12).lineHeight(19).fontColor($r('app.color.error_color'))
        if (this.notice) Text(this.notice).id('codex-notice').fontSize(12).lineHeight(19).fontColor($r('app.color.success_color'))
      }.width('100%').constraintSize({ maxWidth: 720 }).padding({ left: 20, right: 20, top: 14, bottom: 24 }).alignItems(HorizontalAlign.Start)
    }.id('codex-account-panel').width('100%').height('100%').align(Alignment.TopStart)
  }
}
