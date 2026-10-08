import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { McpPage } from './McpPage';
import { PetsPage } from '../../task-status/components/PetsPage';
import { TaskCardsPage } from '../../task-status/components/TaskCardsPage';
import { MembershipPage } from './MembershipPage';
import { AboutPage } from './AboutPage';
import { SettingsRow } from './SettingsRow';
import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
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
  @Prop configurationRequest: string = '';
  onConfigurationApplied: (request: string) => void = (_request: string): void => {};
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
  onLeaveAllowed: () => void = (): void => {};
  onLeaveCancelled: () => void = (): void => {};
  @StorageProp('settingsDraftError') private draftError: string = '';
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
  private settingsDetailWidth(): number { return Math.max(0, this.viewportWidth - settingsSidebarWidth(this.viewportWidth)); }
  private settingsDetailBackVisible(): boolean { return !settingsUseSplit(this.viewportWidth) || !settingsRootDetail(this.settingsPages); }
  private settingsPageTitle(): string {
    if (this.activeSettingsPage() === 'accounts') return '模型服务';
    if (this.activeSettingsPage() === 'agents') return 'AGENTS.md';
    if (this.activeSettingsPage() === 'plugins') return '插件';
    if (this.activeSettingsPage() === 'task-cards') return '任务卡片';
    if (this.activeSettingsPage() === 'pets') return 'Pets';
    if (this.activeSettingsPage() === 'terminal') return 'App 外观';
    if (this.activeSettingsPage() === 'connections') return 'SSH 连接';
    if (this.activeSettingsPage() === 'host') return this.hostEditor.id ? '编辑连接' : '添加连接';
    return '设置';
  }

  @Builder
  private settingsOverview() {
    Column({ space: 0 }) {
      ForEach(SETTINGS_GROUPS, (group: SettingsNavigationGroup) => {
        Text(group.title).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          .padding({ top: ComponentMetrics.spaceXl, bottom: ComponentMetrics.spaceSm }).width('100%')
        ForEach(group.items, (entry: SettingsNavigationItem) => {
          SettingsRow({ rowId: 'settings-' + entry.category, icon: entry.icon, title: entry.title,
            onOpen: (): void => this.onOpenPage(entry.category) })
        }, (entry: SettingsNavigationItem) => entry.category)
      }, (group: SettingsNavigationGroup) => group.title)
      Button({ type: ButtonType.Normal }) { AppBrand({ iconSize: 26, textSize: 13 }) }
        .id('settings-about').height(56).padding({ left: 0, right: 16 }).backgroundColor(Color.Transparent)
        .accessibilityText('关于 AgentGo，查看版本信息').onClick(() => this.onOpenPage('about'))
    }.width('100%').padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start)
  }

  @Builder private connectionRow(host: HostProfile) {
    SettingsRow({ rowId: 'settings-host-' + host.id, icon: 'server', title: host.name,
      description: host.username + '@' + host.hostname + ':' + host.port,
      status: host.authentication === 'privateKey' ? 'SSH 密钥' : '密码', onOpen: (): void => this.onOpenHost(host) })
  }

  @Builder private connectionSettings() {
    Column({ space: 0 }) {
      Row() {
        Text('我的设备').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Text(this.configuredHosts().length + ' 台').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_muted'))
      }.width('100%').padding({ bottom: ComponentMetrics.spaceMd })
        .border({ width: { bottom: 0.5 }, color: $r('app.color.settings_divider') })
      if (this.configuredHosts().length === 0) {
        Column({ space: ComponentMetrics.spaceSm }) {
          Text('添加你的第一台设备').fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text('保存 SSH 连接，开始远程任务。').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
        }.id('settings-hosts-empty').width('100%').padding({ top: ComponentMetrics.spaceSection, bottom: ComponentMetrics.spaceSection }).alignItems(HorizontalAlign.Start)
      } else {
        Column() {
          ForEach(this.configuredHosts(), (host: HostProfile) => { this.connectionRow(host) }, (host: HostProfile) => host.id)
        }.id('settings-host-list').width('100%')
      }
    }.width('100%').padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl }).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private settingsDetailPage() {
    Column() {
      if (this.activeSettingsPage() !== 'plugins' && this.activeSettingsPage() !== 'plugin-proxy') SettingsHeader({ title: this.settingsPageTitle(),
        backLabel: this.activeSettingsPage() === 'host' ? 'SSH 连接' : this.activeSettingsPage() === 'overview' ? '工作区' : '设置',
        backVisible: this.settingsDetailBackVisible(), actionEnabled: !this.hostEditor.deleteBusy,
        actionLabel: this.activeSettingsPage() === 'connections' ? '添加' : '', actionId: 'settings-add-host',
        onBack: () => this.onBack(), onAction: () => this.onOpenHost() })
      if (this.activeSettingsPage() === 'plugins' || this.activeSettingsPage() === 'plugin-proxy') {
        BuiltinPluginsPage({ hosts: this.hosts, rootBackVisible: this.settingsDetailBackVisible(), tasks: this.tasks, viewportWidth: this.settingsDetailWidth(),
              onOpenTask: (target: string, sessionId: string): void => this.onOpenTask(target, sessionId),
              leaveRequest: this.editors.pluginsLeaveRequest, backRequest: this.editors.pluginsBack,
              onEditorState: (state: EditorStatus) => { this.editors.pluginsEditorState = state; },
              onLeaveAllowed: (_id: number) => this.onLeaveAllowed(), onLeaveCancelled: (_id: number) => this.onLeaveCancelled(),
              onClose: () => this.onBack(), showNetwork: this.activeSettingsPage() === 'plugin-proxy',
              onOpenNetwork: (): void => this.onOpenPage('plugin-proxy') }).layoutWeight(1)
      } else Scroll(this.settingsScroller) {
        Column() {
          if (this.activeSettingsPage() === 'overview') this.settingsOverview()
          else if (this.activeSettingsPage() === 'connections') this.connectionSettings()
          else HostEditor({ hostEditor: this.hostEditor, credentials: this.credentials, viewportWidth: this.settingsDetailWidth(),
            savedName: this.hosts.find((host: HostProfile) => host.id === this.hostEditor.id)?.name ?? '',
            removalDescription: this.removalDescription, onManageCredentials: this.onManageCredentials,
            onTest: this.onTestHost, onSave: this.onSaveHost, onDelete: this.onDeleteHost })
          if (this.activeSettingsPage() === 'host' && this.hostEditor.id && !this.hostEditor.deleteConfirm) {
            Button('删除此连接', { type: ButtonType.Normal }).id('host-delete').height(44).margin({ left: 16, bottom: 16 })
              .backgroundColor(Color.Transparent).fontColor($r('app.color.error_color')).fontSize(13).enabled(!this.hostEditor.deleteBusy)
              .onClick(() => this.onRequestHostRemoval())
          }
        }.width('100%')
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }

  build() {
    Stack() {
      SafeAreaPaint({ coverTop: true, paintColor: $r('app.color.settings_background') })
      Row() {
        if (settingsUseSplit(this.viewportWidth)) {
          SettingsSidebar({ selected: settingsCategory(this.settingsPages), onSelect: (category: SettingsCategory) => this.onSelectCategory(category),
            onExit: () => this.onExit() })
            .width(settingsSidebarWidth(this.viewportWidth)).height('100%').enabled(!this.hostEditor.deleteBusy)
        }
        // Keep a single detail subtree: changing width must not remount editors or discard drafts.
        Column() {
          if (this.draftError) {
            Row({ space: ComponentMetrics.spaceSm }) {
              Text(this.draftError).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.error_color')).layoutWeight(1)
              Button('重试', { type: ButtonType.Normal }).height(ComponentMetrics.touchSize).backgroundColor(Color.Transparent)
                .onClick((): void => { SettingsDrafts.flush(); })
            }.width('100%').padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset })
          }
          if (this.activeSettingsPage() === 'credentials') {
            CredentialsPage({ hosts: this.configuredHosts(), viewportWidth: this.settingsDetailWidth(), backRequest: this.editors.credentialsBack,
              configurationRequest: this.configurationRequest, onConfigurationApplied: this.onConfigurationApplied,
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
              configurationRequest: this.configurationRequest, onConfigurationApplied: this.onConfigurationApplied,
              rootBackVisible: this.settingsDetailBackVisible(), leaveRequest: this.editors.accountsLeaveRequest,
              onEditorState: (state: EditorStatus) => { this.editors.accountsEditorState = state; },
              onLeaveAllowed: (_id: number) => this.onLeaveAllowed(), onLeaveCancelled: (_id: number) => this.onLeaveCancelled(),
              onClose: () => this.onBack(), onChanged: () => { this.onAccountsChanged(); },
              onVerify: (account: AgentAccountInfo) => this.onVerifyAccount(account) })
          } else if (this.activeSettingsPage() === 'mcp') {
            McpPage({ hosts: this.hosts, viewportWidth: this.settingsDetailWidth(), rootBackVisible: this.settingsDetailBackVisible(), onClose: this.onBack,
              leaveRequest: this.editors.mcpLeaveRequest,
              onEditorState: (state: EditorStatus) => { this.editors.mcpEditorState = state; },
              onLeaveAllowed: () => this.onLeaveAllowed(), onLeaveCancelled: () => this.onLeaveCancelled() })
          } else if (this.activeSettingsPage() === 'task-cards') {
            TaskCardsPage({ rootBackVisible: this.settingsDetailBackVisible(), viewportWidth: this.settingsDetailWidth(), onClose: this.onBack })
          } else if (this.activeSettingsPage() === 'pets') {
            PetsPage({ rootBackVisible: this.settingsDetailBackVisible(), viewportWidth: this.settingsDetailWidth(), onClose: this.onBack })
          } else if (this.activeSettingsPage() === 'agents') {
            AgentsInstructionsPage({ hosts: this.hosts, viewportWidth: this.settingsDetailWidth(),
              backRequest: this.editors.instructionsBack, rootBackVisible: this.settingsDetailBackVisible(),
              leaveRequest: this.editors.instructionsLeaveRequest,
              onEditorState: (state: EditorStatus) => { this.editors.instructionsEditorState = state; },
              onLeaveAllowed: (_id: number) => this.onLeaveAllowed(), onLeaveCancelled: (_id: number) => this.onLeaveCancelled(),
              onClose: () => this.onBack() })
          } else if (this.activeSettingsPage() === 'terminal') {
            TerminalAppearancePage({ preferences: this.terminalPreferences, viewportWidth: this.settingsDetailWidth(),
              rootBackVisible: this.settingsDetailBackVisible(), onClose: () => this.onBack() })
          } else if (this.activeSettingsPage() === 'about') {
            AboutPage({ rootBackVisible: this.settingsDetailBackVisible(), onClose: this.onBack })
          } else if (this.activeSettingsPage() === 'feedback') {
            FeedbackPage({ rootBackVisible: this.settingsDetailBackVisible(), onClose: () => this.onBack() })
          } else this.settingsDetailPage()
        }.id('settings-detail').layoutWeight(1).height('100%')
      }.id('settings-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
    }.width('100%').height('100%')
  }
}
