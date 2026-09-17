import { ProjectProfile } from '../../../core/workspace/WorkbenchModels';
import { SettingsHeader } from './SettingsHeader';
import { FeedbackPage } from './FeedbackPage';
import { BuiltinPluginsPage } from './BuiltinPluginsPage';
import { AgentsInstructionsPage } from './AgentsInstructionsPage';
import { AppBrand } from '../../../shared/components/AppBrand';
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
  @Prop projects: ProjectProfile[] = [];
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
  onTerminalPreview: (preferences: TerminalPreferences) => void = (_preferences: TerminalPreferences): void => {};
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
    if (this.activeSettingsPage() === 'agents') return 'AGENTS.md';
    if (this.activeSettingsPage() === 'plugins') return '插件';
    if (this.activeSettingsPage() === 'plugin-proxy') return '网络代理';
    if (this.activeSettingsPage() === 'terminal') return 'App 外观';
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
      Text('连接与服务').fontSize(12).fontColor($r('app.color.text_muted')).width('100%')
      this.settingsRow('settings-connections', 'server', 'SSH 连接', '管理远程机器与连接配置',
        this.configuredHosts().length + ' 台', (): void => this.onOpenPage('connections'))
      this.settingsRow('settings-accounts', 'agent', '模型服务', '统一管理模型服务和 API Key',
        this.agentAccounts.length + ' 项', (): void => this.onOpenPage('accounts'))
      Text('安全').fontSize(12).fontColor($r('app.color.text_muted')).padding({ top: 12 }).width('100%')
      this.settingsRow('settings-credentials', 'shield', '密钥与密码', '生成、导入与管理登录凭据',
        this.credentials.length + ' 项', (): void => this.onOpenPage('credentials'))
      Text('工作偏好').fontSize(12).fontColor($r('app.color.text_muted')).padding({ top: 12 }).width('100%')
      this.settingsRow('settings-terminal', 'palette', 'App 外观', '主题、界面字号与终端字体', '', (): void => this.onOpenPage('terminal'))
      this.settingsRow('settings-agents', 'file', 'AGENTS.md', '查看与编辑远程项目指令', '', (): void => this.onOpenPage('agents'))
      this.settingsRow('settings-plugins', 'settings', '插件', '按需启用网络代理与 Agent 扩展', '', (): void => this.onOpenPage('plugins'))
      Text('帮助与支持').fontSize(12).fontColor($r('app.color.text_muted')).padding({ top: 12 }).width('100%')
      this.settingsRow('settings-feedback', 'chat', '问题与反馈', '问题、建议与本地草稿', '', (): void => this.onOpenPage('feedback'))
      AppBrand({ iconSize: 26, textSize: 13 }).padding({ top: 18, bottom: 6 })
    }.width('100%').padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start)
  }

  private connectionCredential(host: HostProfile): string {
    const credential = this.credentials.find((item: CredentialInfo) => item.id === host.credentialId);
    if (credential) return credential.name;
    return host.authentication === 'privateKey' ? '连接时提供私钥' : '连接时输入密码';
  }

  @Builder private connectionCard(host: HostProfile) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 10 }) {
        Row({ space: 10 }) {
          Row() { WorkbenchIcon({ name: 'server', iconSize: 20 }) }
            .width(36).height(36).justifyContent(FlexAlign.Center).borderRadius(10)
            .backgroundColor($r('app.color.panel_background'))
          Column({ space: 3 }) {
            Text(host.name).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            Text(host.authentication === 'privateKey' ? 'SSH 密钥认证' : 'SSH 密码认证')
              .fontSize(11).fontColor($r('app.color.text_secondary')).width('100%')
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          WorkbenchIcon({ name: 'chevron-right', iconSize: 16 })
        }.width('100%')
        Text(host.username + '@' + host.hostname + ':' + host.port).fontSize(12).fontFamily('monospace')
          .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%').height(22)
        Row({ space: 8 }) {
          WorkbenchIcon({ name: host.authentication === 'privateKey' ? 'key' : 'lock', iconSize: 14,
            color: $r('app.color.text_muted') })
          Text(this.connectionCredential(host)).fontSize(11).fontColor($r('app.color.text_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        }.width('100%').constraintSize({ minHeight: 20 })
      }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
    }.id('settings-host-' + host.id).width('100%').padding(0).borderRadius(12)
      .border({ width: 1, radius: 14, color: $r('app.color.divider_color') }).backgroundColor($r('app.color.panel_background'))
      .accessibilityText('编辑连接 ' + host.name + '，' + host.username + '@' + host.hostname + '，端口 ' + host.port.toString())
      .onClick(() => this.onOpenHost(host))
  }

  @Builder
  private connectionSettings() {
    Column({ space: 12 }) {
      Row() {
        Text('已保存的连接').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Text(this.configuredHosts().length + ' 台机器').fontSize(11).fontColor($r('app.color.text_muted'))
      }.width('100%')
      if (this.configuredHosts().length === 0) {
        Column({ space: 6 }) {
          Text('还没有 SSH 连接').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text('添加机器后，可在项目中绑定它的远程目录。').fontSize(12).lineHeight(18)
            .fontColor($r('app.color.text_secondary'))
        }.id('settings-hosts-empty').width('100%').padding(16).alignItems(HorizontalAlign.Start)
          .borderRadius(12).border({ width: 1, radius: 14, color: $r('app.color.divider_color') })
          .backgroundColor($r('app.color.raised_background'))
      } else {
        GridRow({ columns: this.settingsDetailWidth() >= 580 ? 2 : 1, gutter: 12 }) {
          ForEach(this.configuredHosts(), (host: HostProfile) => {
            GridCol() { this.connectionCard(host) }
          }, (host: HostProfile) => host.id)
        }.id('settings-host-cards').width('100%')
      }
    }.width('100%').padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private settingsDetailPage() {
    Column() {
      SettingsHeader({ title: this.settingsPageTitle(),
        description: this.activeSettingsPage() === 'connections' ? '管理远程机器与 SSH 连接。' : '',
        backVisible: this.settingsDetailBackVisible(), actionEnabled: !this.hostEditor.deleteBusy,
        actionLabel: this.activeSettingsPage() === 'connections' ? '添加连接' : '', actionId: 'settings-add-host',
        onBack: this.onBack, onAction: () => this.onOpenHost() })
      Scroll(this.settingsScroller) {
        Column() {
          if (this.activeSettingsPage() === 'overview') this.settingsOverview()
          else if (this.activeSettingsPage() === 'connections') this.connectionSettings()
          else if (this.activeSettingsPage() === 'plugins' || this.activeSettingsPage() === 'plugin-proxy') {
            BuiltinPluginsPage({ hosts: this.hosts, viewportWidth: Math.min(1000, this.settingsDetailWidth()),
              showNetwork: this.activeSettingsPage() === 'plugin-proxy',
              onOpenNetwork: (): void => this.onOpenPage('plugin-proxy') })
          }
          else HostEditor({ hostEditor: this.hostEditor, credentials: this.credentials,
            savedName: this.hosts.find((host: HostProfile) => host.id === this.hostEditor.id)?.name ?? '',
            removalDescription: this.removalDescription, onManageCredentials: this.onManageCredentials,
            onTest: this.onTestHost, onSave: this.onSaveHost, onDelete: this.onDeleteHost })
          if (this.activeSettingsPage() === 'host' && this.hostEditor.id && !this.hostEditor.deleteConfirm) {
            Button('删除此连接', { type: ButtonType.Normal }).id('host-delete').height(44).margin({ left: 16, bottom: 16 })
              .backgroundColor(Color.Transparent).fontColor($r('app.color.error_color')).fontSize(13).enabled(!this.hostEditor.deleteBusy)
              .onClick(() => this.onRequestHostRemoval())
          }
        }.width(Math.min(this.activeSettingsPage() === 'connections' || this.activeSettingsPage() === 'plugins' ? 1000 : 680, this.settingsDetailWidth()))
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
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
          AgentAccountsPage({ hosts: this.hosts, viewportWidth: this.settingsDetailWidth(), backRequest: this.editors.accountsBack,
            rootBackVisible: this.settingsDetailBackVisible(), leaveRequest: this.editors.accountsLeaveRequest,
            onEditorState: (state: EditorStatus) => { this.editors.accountsEditorState = state; },
            onLeaveAllowed: (_id: number) => this.onLeaveAllowed(), onLeaveCancelled: (_id: number) => this.onLeaveCancelled(),
            onClose: () => this.onBack(), onChanged: () => { this.onAccountsChanged(); },
            onVerify: (account: AgentAccountInfo) => this.onVerifyAccount(account) })
        } else if (this.activeSettingsPage() === 'agents') {
          AgentsInstructionsPage({ projects: this.projects, hosts: this.hosts, viewportWidth: this.settingsDetailWidth(),
            backRequest: this.editors.instructionsBack, rootBackVisible: this.settingsDetailBackVisible(),
            leaveRequest: this.editors.instructionsLeaveRequest,
            onEditorState: (state: EditorStatus) => { this.editors.instructionsEditorState = state; },
            onLeaveAllowed: (_id: number) => this.onLeaveAllowed(), onLeaveCancelled: (_id: number) => this.onLeaveCancelled(),
            onClose: () => this.onBack() })
        } else if (this.activeSettingsPage() === 'terminal') {
          TerminalAppearancePage({ preferences: this.terminalPreferences, viewportWidth: this.settingsDetailWidth(),
            rootBackVisible: this.settingsDetailBackVisible(), onChange: (value: TerminalPreferences) => this.onTerminalChange(value),
            onPreview: (value: TerminalPreferences) => this.onTerminalPreview(value),
            onClose: () => this.onBack() })
        } else if (this.activeSettingsPage() === 'feedback') {
          FeedbackPage({ rootBackVisible: this.settingsDetailBackVisible(), onClose: () => this.onBack() })
        } else this.settingsDetailPage()
      }.id('settings-detail').layoutWeight(1).height('100%')
    }.id('settings-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
