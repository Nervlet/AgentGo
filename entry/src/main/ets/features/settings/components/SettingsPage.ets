import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { AgentAccountInfo, AgentAccountValidation } from '../../../core/agent/AgentAccount';
import { EditorStatus } from '../../../shared/model/EditorStatus';
import { TerminalPreferences } from '../../terminal/model/TerminalPreferences';
import { TerminalAppearancePage } from '../../terminal/components/TerminalAppearancePage';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';
import { HostEditorState } from '../model/HostEditorState';
import { SettingsEditorState } from '../model/SettingsEditorState';
import { HostEditor } from './HostEditor';
import { CredentialsPage } from './CredentialsPage';
import { AgentAccountsPage } from './AgentAccountsPage';
import { SettingsSidebar } from './SettingsSidebar';
import { SettingsPageRoute, SettingsCategory, settingsCategory, settingsUseSplit, settingsSidebarWidth, settingsRootDetail } from '../model/SettingsNavigation';

/** Owns the stable settings detail tree; routing decisions remain with the workbench. */
@Component
export struct SettingsPage {
  @Prop settingsPages: SettingsPageRoute[] = [];
  @Prop viewportWidth: number = 700;
  @Prop hosts: HostProfile[] = [];
  @Prop credentials: CredentialInfo[] = [];
  @Prop agentAccounts: AgentAccountInfo[] = [];
  @Prop terminalPreferences: TerminalPreferences;
  @Prop backLabel: string = '返回工作台';
  @Prop removalDescription: string = '';
  @Prop @Watch('resetSettingsScroll') scrollRequest: number = 0;
  @ObjectLink hostEditor: HostEditorState;
  @ObjectLink editors: SettingsEditorState;
  onOpenPage: (page: SettingsPageRoute) => void = (_page: SettingsPageRoute): void => {};
  onSelectCategory: (category: SettingsCategory) => void = (_category: SettingsCategory): void => {};
  onExit: () => void = (): void => {};
  onBack: () => void = (): void => {};
  onOpenHost: (host?: HostProfile) => void = (_host?: HostProfile): void => {};
  onRequestHostRemoval: () => void = (): void => {};
  onDeleteHost: () => void = (): void => {};
  onSaveHost: () => void = (): void => {};
  onTestHost: () => void = (): void => {};
  onManageCredentials: (kind: string) => void = (_kind: string): void => {};
  onSelectCredential: (credential: CredentialInfo) => void = (_credential: CredentialInfo): void => {};
  onCredentialsChanged: () => void = (): void => {};
  onCredentialDeleted: (id: string) => void = (_id: string): void => {};
  onAccountsChanged: () => void = (): void => {};
  onVerifyAccount: (account: AgentAccountInfo) => Promise<AgentAccountValidation> = (_account: AgentAccountInfo): Promise<AgentAccountValidation> => Promise.reject(new Error('模型验证未连接'));
  onTerminalChange: (preferences: TerminalPreferences) => void = (_preferences: TerminalPreferences): void => {};
  onLeaveAllowed: () => void = (): void => {};
  onLeaveCancelled: () => void = (): void => {};
  private settingsScroller: Scroller = new Scroller();
  private scrollTimer: number = -1;

  aboutToAppear(): void { this.resetSettingsScroll(); }
  aboutToDisappear(): void {
    if (this.scrollTimer !== -1) clearTimeout(this.scrollTimer);
    this.scrollTimer = -1;
  }
  private resetSettingsScroll(): void {
    if (this.scrollTimer !== -1) clearTimeout(this.scrollTimer);
    this.scrollTimer = setTimeout((): void => {
      this.scrollTimer = -1; this.settingsScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    }, 40);
  }
  private configuredHosts(): HostProfile[] { return this.hosts; }
  private activeSettingsPage(): SettingsPageRoute | '' { return this.settingsPages[this.settingsPages.length - 1] ?? ''; }
  private settingsDetailWidth(): number { return this.viewportWidth - settingsSidebarWidth(this.viewportWidth); }
  private settingsDetailBackVisible(): boolean { return !settingsUseSplit(this.viewportWidth) || !settingsRootDetail(this.settingsPages); }
  private settingsPageTitle(): string {
    if (this.activeSettingsPage() === 'accounts') return '模型服务';
    if (this.activeSettingsPage() === 'plugins') return '内置插件';
    if (this.activeSettingsPage() === 'terminal') return '终端外观';
    if (this.activeSettingsPage() === 'connections') return 'SSH 连接';
    if (this.activeSettingsPage() === 'host') return this.hostEditor.id ? '编辑连接' : '添加连接';
    return '设置';
  }

  @Builder
  private settingsRow(id: string, icon: string, title: string, description: string, detail: string, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        WorkbenchIcon({ name: icon, iconSize: 20 })
        Column({ space: 4 }) {
          Text(title).fontSize(15).fontColor($r('app.color.text_primary')).width('100%')
          Text(description).fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (detail.length > 0) Text(detail).fontSize(12).fontColor($r('app.color.text_muted'))
        WorkbenchIcon({ name: 'chevron-right', iconSize: 16 })
      }.width('100%').padding({ left: 14, right: 12, top: 14, bottom: 14 })
    }.id(id).width('100%').constraintSize({ minHeight: 64 }).padding(0).borderRadius(10)
      .backgroundColor($r('app.color.raised_background')).accessibilityText(title).onClick(action)
  }

  @Builder
  private settingsOverview() {
    Column({ space: 10 }) {
      Text('工作区').fontSize(12).fontColor($r('app.color.text_muted')).width('100%')
      this.settingsRow('settings-connections', 'server', 'SSH 连接', '管理远程机器与连接配置',
        this.configuredHosts().length + ' 台', (): void => this.onOpenPage('connections'))
      this.settingsRow('settings-credentials', 'shield', '密钥与密码', '生成、导入与管理登录凭据',
        this.credentials.length + ' 项', (): void => this.onOpenPage('credentials'))
      this.settingsRow('settings-accounts', 'agent', '模型服务', '统一管理模型服务和 API Key',
        this.agentAccounts.length + ' 项', (): void => this.onOpenPage('accounts'))
      this.settingsRow('settings-terminal', 'terminal', '终端外观', '字体、图标与字号', '', (): void => this.onOpenPage('terminal'))
      this.settingsRow('settings-plugins', 'settings', '内置插件', '查看随远端组件提供的能力', '', (): void => this.onOpenPage('plugins'))
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private connectionSettings() {
    Column({ space: 10 }) {
      if (this.configuredHosts().length === 0) {
        Column({ space: 6 }) {
          Text('还没有 SSH 连接').fontSize(13).fontColor($r('app.color.text_primary'))
          Text('添加机器后，可在项目中绑定它的远程目录。').fontSize(12).lineHeight(18)
            .fontColor($r('app.color.text_secondary'))
        }.id('settings-hosts-empty').width('100%').padding(14).alignItems(HorizontalAlign.Start)
          .borderRadius(8).backgroundColor($r('app.color.raised_background'))
      }
      ForEach(this.configuredHosts(), (host: HostProfile) => {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 10 }) {
            WorkbenchIcon({ name: 'server', iconSize: 19 })
            Column({ space: 4 }) {
              Text(host.name).fontSize(14).fontColor($r('app.color.text_primary')).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
              Text(host.username + '@' + host.hostname + ':' + host.port.toString())
                .fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Text('已保存').fontSize(10).fontColor($r('app.color.text_muted'))
            WorkbenchIcon({ name: 'chevron-right', iconSize: 14 })
          }.width('100%').padding(12)
        }.id('settings-host-' + host.id).width('100%').constraintSize({ minHeight: 60 }).padding(0).borderRadius(8)
          .backgroundColor($r('app.color.raised_background')).accessibilityText('编辑连接 ' + host.name)
          .onClick(() => this.onOpenHost(host))
      }, (host: HostProfile) => host.id)
      Text('连接配置在这里管理。进入项目终端后进行指纹确认和身份认证。').fontSize(11).lineHeight(17)
        .fontColor($r('app.color.text_muted')).width('100%')
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
  }

  @Builder private builtinPlugins() {
    Column({ space: 12 }) {
      Text('内置插件').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text('由 Nervlet 维护，随远端组件一起安装和更新。').fontSize(13).fontColor($r('app.color.text_secondary'))
      Text('项目上下文').fontSize(14).fontColor($r('app.color.text_primary'))
      Text('读取当前项目的 AGENTS.md，使用固定的内置扩展。').fontSize(12).fontColor($r('app.color.text_secondary'))
    }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
  }

  @Builder
  private settingsDetailPage() {
    Column() {
      Row({ space: 4 }) {
        if (this.settingsDetailBackVisible()) {
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
            .id('settings-page-back').width(44).height(44).padding(0).borderRadius(0)
            .backgroundColor(Color.Transparent).accessibilityText(this.backLabel)
            .enabled(!this.hostEditor.deleteBusy)
            .onClick(() => this.onBack())
        }
        Text(this.settingsPageTitle()).fontSize(17).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
          .padding({ left: this.settingsDetailBackVisible() ? 0 : 16 })
        if (this.activeSettingsPage() === 'connections') {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 4 }) {
              WorkbenchIcon({ name: 'plus', iconSize: 17 })
              Text('添加').fontSize(13).fontColor($r('app.color.text_primary'))
            }
          }.id('settings-add-host').height(44).padding({ left: 12, right: 12 }).borderRadius(0)
            .backgroundColor(Color.Transparent).accessibilityText('添加 SSH 连接').onClick(() => this.onOpenHost())
        }
        if (this.activeSettingsPage() === 'host' && this.hostEditor.id && !this.hostEditor.deleteConfirm) {
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: '删除', icon: 'trash', color: $r('app.color.error_color'), textSize: 13 })
          }.accessibilityText('删除').id('host-delete').height(44).fontSize(13)
            .padding({ left: 16, right: 16 }).backgroundColor(Color.Transparent).fontColor($r('app.color.error_color'))
            .accessibilityText('删除已保存的连接').onClick(() => this.onRequestHostRemoval())
        }
      }.height(44).width('100%').padding({ right: 4 })
        .border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
      Scroll(this.settingsScroller) {
        Column() {
          if (this.activeSettingsPage() === 'overview') this.settingsOverview()
          else if (this.activeSettingsPage() === 'connections') this.connectionSettings()
          else if (this.activeSettingsPage() === 'plugins') this.builtinPlugins()
          else HostEditor({ hostEditor: this.hostEditor, credentials: this.credentials,
            savedName: this.hosts.find((host: HostProfile) => host.id === this.hostEditor.id)?.name ?? '',
            removalDescription: this.removalDescription, onManageCredentials: this.onManageCredentials,
            onTest: this.onTestHost, onSave: this.onSaveHost, onDelete: this.onDeleteHost })
        }.width(Math.min(680, this.settingsDetailWidth()))
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
    }.width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }

  build() {
    Row() {
      if (settingsUseSplit(this.viewportWidth)) {
        SettingsSidebar({ selected: settingsCategory(this.settingsPages), hostCount: this.configuredHosts().length,
          credentialCount: this.credentials.length, accountCount: this.agentAccounts.length, onSelect: (category: SettingsCategory) => this.onSelectCategory(category),
          onExit: () => this.onExit() })
          .width(settingsSidebarWidth(this.viewportWidth)).height('100%').enabled(!this.hostEditor.deleteBusy)
      }
      // Keep a single detail subtree: changing width must not remount editors or discard drafts.
      Column() {
        if (this.activeSettingsPage() === 'credentials') {
          CredentialsPage({ hosts: this.configuredHosts(), viewportWidth: this.settingsDetailWidth(), backRequest: this.editors.credentialsBack,
            rootBackVisible: this.settingsDetailBackVisible(), leaveRequest: this.editors.credentialsLeaveRequest,
            selectionMode: this.editors.credentialSelectionMode, selectionKind: this.editors.credentialSelectionKind,
            onEditorState: (state: EditorStatus) => { this.editors.credentialsEditorState = state; },
            onLeaveAllowed: (_id: number) => this.onLeaveAllowed(), onLeaveCancelled: (_id: number) => this.onLeaveCancelled(),
            onSelected: (credential: CredentialInfo) => this.onSelectCredential(credential),
            onClose: () => this.onBack(), onChanged: () => { this.onCredentialsChanged(); },
            onDeleted: (id: string) => this.onCredentialDeleted(id) })
        } else if (this.activeSettingsPage() === 'accounts') {
          AgentAccountsPage({ viewportWidth: this.settingsDetailWidth(), backRequest: this.editors.accountsBack,
            rootBackVisible: this.settingsDetailBackVisible(), leaveRequest: this.editors.accountsLeaveRequest,
            onEditorState: (state: EditorStatus) => { this.editors.accountsEditorState = state; },
            onLeaveAllowed: (_id: number) => this.onLeaveAllowed(), onLeaveCancelled: (_id: number) => this.onLeaveCancelled(),
            onClose: () => this.onBack(), onChanged: () => { this.onAccountsChanged(); },
            onVerify: (account: AgentAccountInfo) => this.onVerifyAccount(account) })
        } else if (this.activeSettingsPage() === 'terminal') {
          TerminalAppearancePage({ preferences: this.terminalPreferences, viewportWidth: this.settingsDetailWidth(),
            rootBackVisible: this.settingsDetailBackVisible(), onChange: (value: TerminalPreferences) => this.onTerminalChange(value),
            onClose: () => this.onBack() })
        } else this.settingsDetailPage()
      }.id('settings-detail').layoutWeight(1).height('100%')
    }.id('settings-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
