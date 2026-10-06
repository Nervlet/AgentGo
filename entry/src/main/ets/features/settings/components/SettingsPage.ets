import { McpPage } from './McpPage';
import { TaskSurfacePage } from '../../task-status/components/TaskSurfacePage';
import { MembershipPage } from './MembershipPage';
import { AboutPage } from './AboutPage';
import { StatusBadge } from '../../../shared/components/StatusBadge';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { ProjectProfile, TaskSession } from '../../../core/workspace/WorkbenchModels';
import { SettingsHeader } from './SettingsHeader';
import { FeedbackPage } from './FeedbackPage';
import { BuiltinPluginsPage } from './BuiltinPluginsPage';
import { AgentsInstructionsPage } from './AgentsInstructionsPage';
import { AppBrand } from '../../../shared/components/AppBrand';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { AgentAccountInfo, AgentAccountValidation } from '../../../core/agent/AgentAccount';
import { EditorStatus } from '../../../shared/model/EditorStatus';
import { TerminalPreferences } from '../../../core/settings/TerminalPreferences';
import { TerminalAppearancePage } from '../../terminal/components/TerminalAppearancePage';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { HostEditorState } from '../model/HostEditorState';
import { SettingsEditorState } from '../model/SettingsEditorState';
import { HostEditor } from './HostEditor';
import { CredentialsPage } from './CredentialsPage';
import { AgentAccountsPage } from './AgentAccountsPage';
import { SettingsSidebar } from './SettingsSidebar';
import { SettingsPageRoute, SettingsCategory, SETTINGS_GROUPS, SettingsNavigationGroup, SettingsNavigationItem, settingsCategory, settingsUseSplit, settingsSidebarWidth, settingsRootDetail } from '../model/SettingsNavigation';

/** Owns the stable settings detail tree; routing decisions remain with the workbench. */
@Component
export struct SettingsPage {
  @Prop settingsPages: SettingsPageRoute[] = [];
  @Prop viewportWidth: number = 700;
  @Prop verificationHost: string = '';
  @Prop hosts: HostProfile[] = [];
  @Prop projects: ProjectProfile[] = [];
  @Prop tasks: TaskSession[] = [];
  @Prop credentials: CredentialInfo[] = [];
  @Prop agentAccounts: AgentAccountInfo[] = [];
  @Prop terminalPreferences: TerminalPreferences;
  @Prop backLabel: string = '返回工作台';
  @Prop removalDescription: string = '';
  @Prop @Watch('resetSettingsScroll') scrollRequest: number = 0;
  @ObjectLink hostEditor: HostEditorState;
  @ObjectLink editors: SettingsEditorState;
  onOpenPage: (page: SettingsPageRoute) => void = (_page: SettingsPageRoute): void => {};
  onOpenTask: (target: string, sessionId: string) => void = (_target: string, _sessionId: string): void => {};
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
    if (this.activeSettingsPage() === 'agents') return '机器指令';
    if (this.activeSettingsPage() === 'plugins') return '插件';
    if (this.activeSettingsPage() === 'task-status') return '任务卡片与 pet';
    if (this.activeSettingsPage() === 'plugin-proxy') return '网络代理';
    if (this.activeSettingsPage() === 'plugin-cloudflare') return 'Cloudflare Tunnel';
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
      ForEach(SETTINGS_GROUPS, (group: SettingsNavigationGroup) => {
        Text(group.title).fontSize(11).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_muted')).padding({ top: 12 }).width('100%')
        ForEach(group.items, (entry: SettingsNavigationItem) => {
          this.settingsRow('settings-' + entry.category, entry.icon, entry.title, entry.description,
            entry.category === 'connections' ? this.configuredHosts().length + ' 台' : entry.category === 'credentials' ? this.credentials.length + ' 项' :
            entry.category === 'accounts' ? this.agentAccounts.length + ' 项' : '', (): void => this.onOpenPage(entry.category))
        }, (entry: SettingsNavigationItem) => entry.category)
      }, (group: SettingsNavigationGroup) => group.title)
      Button({ type: ButtonType.Normal }) { AppBrand({ iconSize: 26, textSize: 13 }) }
        .id('settings-about').height(56).padding({ left: 0, right: 16 }).backgroundColor(Color.Transparent)
        .accessibilityText('关于 AgentGo，查看版本信息').onClick(() => this.onOpenPage('about'))
    }.width('100%').padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start)
  }

  private connectionCredential(host: HostProfile): string {
    const credential = this.credentials.find((item: CredentialInfo) => item.id === host.credentialId);
    if (credential) return credential.name;
    return host.authentication === 'privateKey' ? '连接时提供私钥' : '连接时输入密码';
  }

  @Builder private connectionCard(host: HostProfile) {
    Button({ type: ButtonType.Normal }) {
      Column({ space: 12 }) {
        Row({ space: 10 }) {
          Row() { WorkbenchIcon({ name: 'server', iconSize: 20, color: $r('app.color.text_secondary') }) }
            .width(36).height(36).justifyContent(FlexAlign.Center).borderRadius(ComponentMetrics.controlRadius)
            .backgroundColor($r('app.color.component_inset'))
          Column({ space: 3 }) {
            Text(host.name).fontSize(15).lineHeight(20).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            Text(host.username + '@' + host.hostname + ':' + host.port).fontSize(12).fontFamily('monospace')
              .fontColor($r('app.color.text_secondary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          WorkbenchIcon({ name: 'chevron-right', iconSize: 14, color: $r('app.color.text_muted') })
        }.width('100%').constraintSize({ minHeight: 40 })
        Divider().strokeWidth(0.5).color($r('app.color.component_border'))
        Row({ space: 8 }) {
          StatusBadge({ label: host.authentication === 'privateKey' ? 'SSH 密钥' : 'SSH 密码', dot: false })
          Text(this.connectionCredential(host)).fontSize(12).fontColor($r('app.color.text_muted')).textAlign(TextAlign.End)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        }.width('100%').constraintSize({ minHeight: 24 })
      }.width('100%').padding(14).alignItems(HorizontalAlign.Start)
    }.id('settings-host-' + host.id).width('100%').padding(0).borderRadius(ComponentMetrics.surfaceRadius)
      .border({ width: 0.5, radius: ComponentMetrics.surfaceRadius, color: $r('app.color.component_border') })
      .backgroundColor($r('app.color.component_surface'))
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
        pluginId: this.activeSettingsPage() === 'plugin-proxy' ? 'network-proxy' : this.activeSettingsPage() === 'plugin-cloudflare' ? 'cloudflare-tunnel' : '',
        description: this.activeSettingsPage() === 'connections' ? '管理远程机器与 SSH 连接。' : '',
        backVisible: this.settingsDetailBackVisible(), actionEnabled: !this.hostEditor.deleteBusy,
        actionLabel: this.activeSettingsPage() === 'connections' ? '添加连接' : '', actionId: 'settings-add-host',
        onBack: () => {
          if (this.activeSettingsPage() === 'plugins' || this.activeSettingsPage() === 'plugin-proxy' || this.activeSettingsPage() === 'plugin-cloudflare') this.editors.pluginsBack++;
          else this.onBack();
        }, onAction: () => this.onOpenHost() })
      if (this.activeSettingsPage() === 'plugins' || this.activeSettingsPage() === 'plugin-proxy' || this.activeSettingsPage() === 'plugin-cloudflare') {
        BuiltinPluginsPage({ hosts: this.hosts, tasks: this.tasks, viewportWidth: this.settingsDetailWidth(),
              onOpenTask: (target: string, sessionId: string): void => this.onOpenTask(target, sessionId),
              leaveRequest: this.editors.pluginsLeaveRequest, backRequest: this.editors.pluginsBack,
              onEditorState: (state: EditorStatus) => { this.editors.pluginsEditorState = state; },
              onLeaveAllowed: (_id: number) => this.onLeaveAllowed(), onLeaveCancelled: (_id: number) => this.onLeaveCancelled(),
              onClose: () => this.onBack(), showNetwork: this.activeSettingsPage() === 'plugin-proxy',
              showCloudflare: this.activeSettingsPage() === 'plugin-cloudflare', onOpenCloudflare: (): void => this.onOpenPage('plugin-cloudflare'),
              onOpenNetwork: (): void => this.onOpenPage('plugin-proxy') }).layoutWeight(1)
      } else Scroll(this.settingsScroller) {
        Column() {
          if (this.activeSettingsPage() === 'overview') this.settingsOverview()
          else if (this.activeSettingsPage() === 'connections') this.connectionSettings()
          else HostEditor({ hostEditor: this.hostEditor, credentials: this.credentials,
            savedName: this.hosts.find((host: HostProfile) => host.id === this.hostEditor.id)?.name ?? '',
            removalDescription: this.removalDescription, onManageCredentials: this.onManageCredentials,
            onTest: this.onTestHost, onSave: this.onSaveHost, onDelete: this.onDeleteHost })
          if (this.activeSettingsPage() === 'host' && this.hostEditor.id && !this.hostEditor.deleteConfirm) {
            Button('删除此连接', { type: ButtonType.Normal }).id('host-delete').height(44).margin({ left: 16, bottom: 16 })
              .backgroundColor(Color.Transparent).fontColor($r('app.color.error_color')).fontSize(13).enabled(!this.hostEditor.deleteBusy)
              .onClick(() => this.onRequestHostRemoval())
          }
        }.width(Math.min(this.activeSettingsPage() === 'connections' || this.activeSettingsPage() === 'plugins' ? 1100 : 760, this.settingsDetailWidth()))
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
        } else if (this.activeSettingsPage() === 'membership') {
          MembershipPage({ rootBackVisible: this.settingsDetailBackVisible(), onClose: this.onBack })
        } else if (this.activeSettingsPage() === 'accounts') {
          AgentAccountsPage({ hosts: this.hosts, viewportWidth: this.settingsDetailWidth(), verificationHost: this.verificationHost, backRequest: this.editors.accountsBack,
            rootBackVisible: this.settingsDetailBackVisible(), leaveRequest: this.editors.accountsLeaveRequest,
            onEditorState: (state: EditorStatus) => { this.editors.accountsEditorState = state; },
            onLeaveAllowed: (_id: number) => this.onLeaveAllowed(), onLeaveCancelled: (_id: number) => this.onLeaveCancelled(),
            onClose: () => this.onBack(), onChanged: () => { this.onAccountsChanged(); },
            onVerify: (account: AgentAccountInfo) => this.onVerifyAccount(account) })
        } else if (this.activeSettingsPage() === 'mcp') {
          McpPage({ rootBackVisible: this.settingsDetailBackVisible(), onClose: this.onBack,
            leaveRequest: this.editors.mcpLeaveRequest,
            onEditorState: (state: EditorStatus) => { this.editors.mcpEditorState = state; },
            onLeaveAllowed: () => this.onLeaveAllowed(), onLeaveCancelled: () => this.onLeaveCancelled() })
        } else if (this.activeSettingsPage() === 'task-status') {
          TaskSurfacePage({ rootBackVisible: this.settingsDetailBackVisible(), viewportWidth: this.settingsDetailWidth(), onClose: this.onBack })
        } else if (this.activeSettingsPage() === 'agents') {
          AgentsInstructionsPage({ hosts: this.hosts, viewportWidth: this.settingsDetailWidth(),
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
        } else if (this.activeSettingsPage() === 'about') {
          AboutPage({ rootBackVisible: this.settingsDetailBackVisible(), onClose: this.onBack })
        } else if (this.activeSettingsPage() === 'feedback') {
          FeedbackPage({ rootBackVisible: this.settingsDetailBackVisible(), onClose: () => this.onBack() })
        } else this.settingsDetailPage()
      }.id('settings-detail').layoutWeight(1).height('100%')
    }.id('settings-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
