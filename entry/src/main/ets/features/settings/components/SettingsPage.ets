import { HuaweiAccountPage } from './HuaweiAccountPage';
import { GeneralSettingsPage } from './GeneralSettingsPage';
import { CloudSyncSettingsPage } from './CloudSyncSettingsPage';
import { localized } from '../../../shared/i18n/Localization';
import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { McpPage } from './McpPage';
import { AboutPage } from './AboutPage';
import { SettingsRow } from './SettingsRow';
import { SettingsAboutRow } from './SettingsAboutRow';
import { SafeAreaPaint } from '../../../shared/components/SafeAreaPaint';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { ProjectProfile, TaskSession } from '../../../core/workspace/WorkbenchModels';
import { PageHeader } from '../../../shared/components/PageHeader';
import { FormAction } from '../../../shared/components/FormAction';
import { FeaturePage } from './FeaturePage';
import { NetworkAccelerationPage } from './NetworkAccelerationPage';
import { AgentsInstructionsPage } from './AgentsInstructionsPage';
import { HostProfile, LocalHostEnvironment } from '../../../core/ssh/HostProfile';
import { deviceInfo } from '@kit.BasicServicesKit';
import { desktopWindowChrome } from '../../../shared/model/WindowChrome';
import { CredentialInfo } from '../../../core/credentials/Credential';
import { AgentAccountInfo, AgentAccountValidation } from '../../../core/agent/AgentAccount';
import { EditorStatus } from '../../../shared/model/EditorStatus';
import { TerminalPreferences } from '../../../core/settings/TerminalPreferences';
import { AppearanceSettingsPage } from './AppearanceSettingsPage';
import { HostEditorState } from '../model/HostEditorState';
import { SettingsEditorState } from '../model/SettingsEditorState';
import { HostEditor } from './HostEditor';
import { CredentialsPage } from './CredentialsPage';
import { AgentAccountsPage } from './AgentAccountsPage';
import { SettingsSidebar } from './SettingsSidebar';
import { settingsContentKind, settingsContentMaxWidth, settingsContentWidth } from '../model/SettingsLayout';
import { SettingsPageRoute, SettingsCategory, isFeaturePage, settingsGroups, SettingsNavigationGroup, SettingsNavigationItem, settingsCategory, settingsUseSplit, settingsSidebarWidth, settingsRootDetail } from '../model/SettingsNavigation';

/** Owns the stable settings detail tree; routing decisions remain with the workbench. */
@Component
export struct SettingsPage {
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }
  private navigationGroups(): SettingsNavigationGroup[] { this.appLanguageRevision; return settingsGroups(this.canAddLocalEnvironment()); }
  private navigationTitle(category: SettingsCategory): string {
    this.appLanguageRevision;
    for (const group of this.navigationGroups()) {
      const entry = group.items.find((item: SettingsNavigationItem): boolean => item.category === category);
      if (entry) return entry.title;
    }
    return '';
  }
  private navigationGroupTitle(category: SettingsCategory): string {
    this.appLanguageRevision;
    return this.navigationGroups().find((group: SettingsNavigationGroup): boolean => group.items[0].category === category)?.title ?? '';
  }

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
  @Prop backLabel: string = '';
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
  onAddLocalHost: (preset: LocalHostEnvironment) => void = (_preset: LocalHostEnvironment): void => {};
  onRequestHostRemoval: () => void = (): void => {};
  onDeleteHost: () => void = (): void => {};
  onSaveHost: () => void = (): void => {};
  onTestHost: () => void = (): void => {};
  onManageCredentials: (kind: string) => void = (_kind: string): void => {};
  onSelectCredential: (credential: CredentialInfo) => void = (_credential: CredentialInfo): void => {};
  onCredentialsChanged: () => void = (): void => {};
  onCredentialDeleted: (id: string) => void = (_id: string): void => {};
  onAccountsChanged: () => void = (): void => {};
  onVerifyAccount: (account: AgentAccountInfo) => Promise<AgentAccountValidation> = (_account: AgentAccountInfo): Promise<AgentAccountValidation> => Promise.reject(new Error(this.localized($r('app.string.settings_model_verification_is_not_connected_603'))));
  onLeaveAllowed: () => void = (): void => {};
  onLeaveCancelled: () => void = (): void => {};
  @StorageProp('settingsDraftError') private draftError: string = '';
  @State private detailPaneWidth: number = 0;
  private settingsScroller: Scroller = new Scroller();
  private scrollTimer: number = -1;

  aboutToAppear(): void { this.resetSettingsScroll(); }
  /**
   * Editors report from aboutToAppear and aboutToDisappear, which run while this page renders.
   * Apply each report after the render, in the order the editors sent them.
   */
  private reportEditor(apply: () => void): void { setTimeout(apply, 0); }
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
  private featureHosts(): HostProfile[] {
    return this.activeSettingsPage() === 'agent-browser' ? this.hosts.filter(host => host.localEnvironment !== 'hishell') : this.hosts;
  }
  private canAddLocalEnvironment(): boolean { return desktopWindowChrome(deviceInfo.deviceType); }
  private hostTitle(): string {
    if (this.hostEditor.localEnvironment === 'hishell') return this.localized($r('app.string.settings_hishell'));
    if (this.hostEditor.localEnvironment === 'linux') return this.localized($r('app.string.settings_linux_dev_engine'));
    return this.localized(this.hostEditor.id ? $r('app.string.settings_edit_connection_604') : $r('app.string.settings_add_connection_605'));
  }
  private activeSettingsPage(): SettingsPageRoute | '' { return this.settingsPages[this.settingsPages.length - 1] ?? ''; }
  private measureDetailPane(size: SizeOptions): void {
    const width = Number(size.width);
    if (Number.isFinite(width) && width > 0 && width !== this.detailPaneWidth) this.detailPaneWidth = width;
  }
  private settingsDetailWidth(): number {
    const available = this.detailPaneWidth || this.viewportWidth - settingsSidebarWidth(this.viewportWidth);
    return settingsContentWidth(available, settingsContentKind(this.activeSettingsPage()));
  }
  private settingsDetailBackVisible(): boolean { return !settingsUseSplit(this.viewportWidth) || !settingsRootDetail(this.settingsPages); }
  private settingsPageTitle(): string {
    if (this.activeSettingsPage() === 'accounts') return this.localized($r('app.string.settings_model_services_52'));
    if (this.activeSettingsPage() === 'agents') return this.localized($r('app.string.settings_agent_instructions'));
    if (this.activeSettingsPage() === 'connections') return this.localized($r('app.string.settings_ssh_connections_48'));
    if (this.activeSettingsPage() === 'local-environments') return this.localized($r('app.string.settings_local_development_environments'));
    if (this.activeSettingsPage() === 'host') return this.hostTitle();
    return this.localized($r('app.string.settings_settings_184'));
  }

  private detailBackLabel(): string {
    if (this.activeSettingsPage() === 'host') return this.localized(this.hostEditor.localEnvironment ?
      $r('app.string.settings_local_development_environments') : $r('app.string.settings_ssh_connections_48'));
    return this.localized(this.activeSettingsPage() === 'overview' ?
      $r('app.string.settings_workspace_611') : $r('app.string.settings_settings_184'));
  }

  @Builder
  private settingsOverview() {
    Column({ space: 0 }) {
      ForEach(this.navigationGroups(), (group: SettingsNavigationGroup) => {
        Text(this.navigationGroupTitle(group.items[0].category)).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          .padding({ top: ComponentMetrics.spaceXl, bottom: ComponentMetrics.spaceSm }).width('100%')
        ForEach(group.items, (entry: SettingsNavigationItem) => {
          SettingsRow({ rowId: 'settings-' + entry.category, icon: entry.icon, title: this.navigationTitle(entry.category),
            onOpen: (): void => this.onOpenPage(entry.category) })
        }, (entry: SettingsNavigationItem) => entry.category)
      }, (group: SettingsNavigationGroup) => group.items[0].category)
      SettingsAboutRow({ onOpen: (): void => this.onOpenPage('about') })
    }.width('100%').padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl }).alignItems(HorizontalAlign.Start)
  }

  @Builder private connectionRow(host: HostProfile) {
    SettingsRow({ rowId: 'settings-host-' + host.id, icon: host.localEnvironment === 'hishell' ? 'terminal' : 'server', title: host.name,
      description: host.username + '@' + host.hostname + ':' + host.port,
      tone: host.localEnvironment ? 'neutral' : '', status: this.localized(host.localEnvironment ? $r('app.string.settings_only_this_device') :
        host.authentication === 'privateKey' ? $r('app.string.settings_ssh_key_365') : $r('app.string.settings_password_364')),
      onOpen: (): void => this.onOpenHost(host) })
  }

  @Builder private localEnvironments() {
    Column() {
      ForEach(this.hosts.filter((host: HostProfile) => !!host.localEnvironment),
        (host: HostProfile) => { this.connectionRow(host) }, (host: HostProfile) => host.id)
      if (this.canAddLocalEnvironment()) {
        SettingsRow({ rowId: 'settings-add-hishell', icon: 'plus', title: this.localized($r('app.string.settings_add_hishell')),
          onOpen: (): void => this.onAddLocalHost('hishell') })
        SettingsRow({ rowId: 'settings-add-fusion', icon: 'plus', title: this.localized($r('app.string.settings_add_linux_dev_engine')),
          onOpen: (): void => this.onAddLocalHost('linux') })
      }
    }.id('settings-local-environments-list').width('100%')
      .padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl })
  }

  @Builder private connectionSettings() {
    Column({ space: 0 }) {
      if (!this.hosts.some((host: HostProfile) => !host.localEnvironment)) {
        Column({ space: ComponentMetrics.spaceSm }) {
          Text(this.localized($r('app.string.settings_add_your_first_device_609'))).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text(this.localized($r('app.string.settings_save_an_ssh_connection_to_start_remote_tasks_610'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary'))
          FormAction({ actionId: 'settings-hosts-empty-add', label: this.localized($r('app.string.settings_add_185')), icon: 'plus', primary: true,
            onAction: (): void => this.onOpenHost() }).margin({ top: ComponentMetrics.spaceSm })
        }.id('settings-hosts-empty').width('100%').padding({ top: ComponentMetrics.spaceSection, bottom: ComponentMetrics.spaceSection }).alignItems(HorizontalAlign.Start)
      } else {
        Column() {
          ForEach(this.hosts.filter((host: HostProfile) => !host.localEnvironment),
            (host: HostProfile) => { this.connectionRow(host) }, (host: HostProfile) => host.id)
        }.id('settings-host-list').width('100%')
      }
    }.width('100%').padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceXl }).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private settingsDetailPage() {
    Column() {
      PageHeader({ title: this.settingsPageTitle(),
        level: this.activeSettingsPage() === 'host' ? 3 : 2,
        backLabel: this.detailBackLabel(),
        backVisible: this.settingsDetailBackVisible(), actionEnabled: !this.hostEditor.deleteBusy,
        actionLabel: this.activeSettingsPage() === 'connections' ? this.localized($r('app.string.settings_add_185')) : '', actionId: 'settings-add-host',
        onBack: () => this.onBack(), onAction: () => this.onOpenHost() })
      Scroll(this.settingsScroller) {
        Column() {
          if (this.activeSettingsPage() === 'overview') this.settingsOverview()
          else if (this.activeSettingsPage() === 'connections') this.connectionSettings()
          else if (this.activeSettingsPage() === 'local-environments') this.localEnvironments()
          else HostEditor({ hostEditor: this.hostEditor, credentials: this.credentials, viewportWidth: this.settingsDetailWidth(),
            savedName: this.hosts.find((host: HostProfile) => host.id === this.hostEditor.id)?.name ?? '',
            removalDescription: this.removalDescription, onManageCredentials: this.onManageCredentials,
            onTest: this.onTestHost, onSave: this.onSaveHost, onDelete: this.onDeleteHost })
          if (this.activeSettingsPage() === 'host' && this.hostEditor.id && !this.hostEditor.deleteConfirm) {
            FormAction({ actionId: 'host-delete', label: this.localized($r('app.string.settings_delete_this_connection_612')), quiet: true, destructive: true,
              available: !this.hostEditor.deleteBusy, onAction: (): void => this.onRequestHostRemoval() })
              .margin({ left: ComponentMetrics.pageInset, bottom: ComponentMetrics.spaceLg })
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
          SettingsSidebar({ selected: settingsCategory(this.settingsPages), showLocalEnvironments: this.canAddLocalEnvironment(),
            onSelect: (category: SettingsCategory) => this.onSelectCategory(category),
            onExit: () => this.onExit() })
            .width(settingsSidebarWidth(this.viewportWidth)).height('100%').enabled(!this.hostEditor.deleteBusy)
        }
        // Keep a single detail subtree: changing width must not remount editors or discard drafts.
        Column() {
          Column() {
            if (this.draftError) {
              Row({ space: ComponentMetrics.spaceSm }) {
                Text(this.draftError).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.error_color')).layoutWeight(1)
                FormAction({ label: this.localized($r('app.string.settings_retry_186')), quiet: true, onAction: (): void => { SettingsDrafts.flush(); } })
              }.width('100%').padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset })
            }
            if (this.activeSettingsPage() === 'credentials') {
              CredentialsPage({ hosts: this.configuredHosts(), viewportWidth: this.settingsDetailWidth(), backRequest: this.editors.credentialsBack,
                configurationRequest: this.configurationRequest, onConfigurationApplied: this.onConfigurationApplied,
                rootBackVisible: this.settingsDetailBackVisible(), leaveRequest: this.editors.credentialsLeaveRequest,
                selectionMode: this.editors.credentialSelectionMode, selectionKind: this.editors.credentialSelectionKind,
                deviceOnlySelection: this.editors.credentialDeviceOnlySelection,
                onEditorState: (state: EditorStatus) => { this.reportEditor((): void => { this.editors.credentialsEditorState = state; }); },
                onLeaveAllowed: (_id: number) => this.onLeaveAllowed(), onLeaveCancelled: (_id: number) => this.onLeaveCancelled(),
                onSelected: (credential: CredentialInfo) => this.onSelectCredential(credential),
                onClose: () => this.onBack(), onChanged: () => { this.onCredentialsChanged(); },
                onDeleted: (id: string) => this.onCredentialDeleted(id) })
            } else if (this.activeSettingsPage() === 'identity') {
              HuaweiAccountPage({ rootBackVisible: this.settingsDetailBackVisible(), onClose: this.onBack })
            } else if (this.activeSettingsPage() === 'general') {
              GeneralSettingsPage({ rootBackVisible: this.settingsDetailBackVisible(), onClose: this.onBack })
            } else if (this.activeSettingsPage() === 'cloud-sync') {
              CloudSyncSettingsPage({ rootBackVisible: this.settingsDetailBackVisible(), onClose: this.onBack })
            } else if (this.activeSettingsPage() === 'accounts') {
              AgentAccountsPage({ hosts: this.hosts, viewportWidth: this.settingsDetailWidth(), verificationHost: this.verificationHost, backRequest: this.editors.accountsBack,
                configurationRequest: this.configurationRequest, onConfigurationApplied: this.onConfigurationApplied,
                rootBackVisible: this.settingsDetailBackVisible(), leaveRequest: this.editors.accountsLeaveRequest,
                onEditorState: (state: EditorStatus) => { this.reportEditor((): void => { this.editors.accountsEditorState = state; }); },
                onLeaveAllowed: (_id: number) => this.onLeaveAllowed(), onLeaveCancelled: (_id: number) => this.onLeaveCancelled(),
                onClose: () => this.onBack(), onChanged: () => { this.onAccountsChanged(); },
                onVerify: (account: AgentAccountInfo) => this.onVerifyAccount(account) })
            } else if (this.activeSettingsPage() === 'mcp') {
              McpPage({ hosts: this.hosts, viewportWidth: this.settingsDetailWidth(), rootBackVisible: this.settingsDetailBackVisible(), onClose: this.onBack,
                leaveRequest: this.editors.mcpLeaveRequest,
                onEditorState: (state: EditorStatus) => { this.reportEditor((): void => { this.editors.mcpEditorState = state; }); },
                onLeaveAllowed: () => this.onLeaveAllowed(), onLeaveCancelled: () => this.onLeaveCancelled() })
            } else if (isFeaturePage(this.activeSettingsPage())) {
              FeaturePage({ feature: this.activeSettingsPage(), hosts: this.featureHosts(), onAddHost: (): void => this.onOpenHost(), tasks: this.tasks, rootBackVisible: this.settingsDetailBackVisible(), onClose: this.onBack,
                onOpenTask: (target: string, sessionId: string): void => this.onOpenTask(target, sessionId),
                leaveRequest: this.editors.featureLeaveRequest,
                onEditorState: (state: EditorStatus) => { this.reportEditor((): void => { this.editors.featureEditorState = state; }); },
                onLeaveAllowed: () => this.onLeaveAllowed(), onLeaveCancelled: () => this.onLeaveCancelled() })
            } else if (this.activeSettingsPage() === 'network') {
              NetworkAccelerationPage({ hosts: this.hosts.filter(host => host.localEnvironment !== 'hishell'), rootBackVisible: this.settingsDetailBackVisible(), viewportWidth: this.settingsDetailWidth(),
                leaveRequest: this.editors.networkLeaveRequest, backRequest: this.editors.networkBack,
                onEditorState: (state: EditorStatus) => { this.reportEditor((): void => { this.editors.networkEditorState = state; }); },
                onLeaveAllowed: (_id: number) => this.onLeaveAllowed(), onLeaveCancelled: (_id: number) => this.onLeaveCancelled(),
                onClose: () => this.onBack() })
            } else if (this.activeSettingsPage() === 'agents') {
              AgentsInstructionsPage({ hosts: this.hosts, viewportWidth: this.settingsDetailWidth(),
                backRequest: this.editors.instructionsBack, rootBackVisible: this.settingsDetailBackVisible(),
                leaveRequest: this.editors.instructionsLeaveRequest,
                onEditorState: (state: EditorStatus) => { this.reportEditor((): void => { this.editors.instructionsEditorState = state; }); },
                onLeaveAllowed: (_id: number) => this.onLeaveAllowed(), onLeaveCancelled: (_id: number) => this.onLeaveCancelled(),
                onClose: () => this.onBack() })
            } else if (this.activeSettingsPage() === 'appearance' || this.activeSettingsPage() === 'terminal') {
              AppearanceSettingsPage({ section: this.activeSettingsPage() === 'terminal' ? 'terminal' : 'app', preferences: this.terminalPreferences, viewportWidth: this.settingsDetailWidth(),
                rootBackVisible: this.settingsDetailBackVisible(), onClose: () => this.onBack() })
            } else if (this.activeSettingsPage() === 'about') {
              AboutPage({ rootBackVisible: this.settingsDetailBackVisible(), onClose: this.onBack })
            } else this.settingsDetailPage()
          }.id('settings-detail-content').width('100%').height('100%').alignItems(HorizontalAlign.Center)
            .constraintSize({ maxWidth: settingsContentMaxWidth(settingsContentKind(this.activeSettingsPage())) })
        }.id('settings-detail').layoutWeight(1).height('100%').alignItems(HorizontalAlign.Center)
          .onSizeChange((_old: SizeOptions, size: SizeOptions): void => this.measureDetailPane(size))
      }.id('settings-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
    }.width('100%').height('100%')
  }
}
