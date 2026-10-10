import { SavedSecretView } from './SavedSecretView';
import { SettingsDrafts } from '../../../core/storage/SettingsDrafts';
import { SettingsRow } from './SettingsRow';
import { ComponentMetrics } from '../../../shared/model/ComponentMetrics';
import { FormField } from '../../../shared/components/FormField';
import { FormAction } from '../../../shared/components/FormAction';
import { FormFeedback } from '../../../shared/components/FormFeedback';
import { LengthMetrics } from '@kit.ArkUI';
import { CodexAccountPanel } from './CodexAccountPanel';
import { HostProfile } from '../../../core/ssh/HostProfile';
import { CodexLoginState } from '../../../core/agent/oauth/CodexOAuth';
import { codexLoginPending, codexLoginLabel } from '../model/CodexAccountEditor';
import { SettingsHeader } from './SettingsHeader';
import { common } from '@kit.AbilityKit';
import { inputMethod } from '@kit.IMEKit';
import {
  AgentAccountInfo, AgentAccountInput, AgentAccountValidation, AgentProvider,
  agentProviderLabel, agentValidationLabel, defaultAgentBaseUrl, agentAccountDirty,
  DEFAULT_AGENT_PROVIDER, agentProviderHint,
  agentSupportsValidation, validAgentProvider, AgentProviderConfig,
  defaultAgentProviderConfig, copyAgentProviderConfig, agentConfigValue, withAgentConfigValue, agentCanKeepKey,
  normalizeAgentAccountBaseUrl, normalizeAgentProviderConfig
} from '../../../core/agent/AgentAccount';
import { AGENT_PROVIDER_PROFILES, AgentProviderProfile, AgentProviderConfigField } from '../../../core/agent/AgentProviderCatalog';
import { EditorStatus } from '../../../shared/model/EditorStatus';
import { AgentAccountRuntime } from '../../../core/agent/AgentAccountRuntime';
import { ApplicationConfiguration, ConfigurationInteraction } from '../../../core/application/ApplicationConfiguration';
import { WorkbenchIcon } from '../../../shared/components/WorkbenchIcon';
import { ActionLabel } from '../../../shared/components/ActionLabel';

interface AccountDraft {
  provider: AgentProvider; selectedId: string; baseUrl: string; config: AgentProviderConfig;
  apiKey: string; requestedCredentialId: string; original?: AgentAccountInfo;
}
interface AccountDraftLocation { page: string; provider: AgentProvider; selectedId: string; }

@Component
export struct AgentAccountsPage {
  @Prop hosts: HostProfile[] = [];
  @Prop viewportWidth: number = 700;
  @Prop verificationHost: string = '';
  @Prop rootBackVisible: boolean = true;
  @Prop @Watch('requestLeave') leaveRequest: number = 0;
  @Prop @Watch('onBackRequest') backRequest: number = 0;
  @Prop @Watch('applyConfigurationRequest') configurationRequest: string = '';
  onConfigurationApplied: (request: string) => void = (_request: string): void => {};
  onClose: () => void = (): void => {};
  onChanged: () => void = (): void => {};
  onDeleted: (id: string) => void = (_id: string): void => {};
  onEditorState: (status: EditorStatus) => void = (_status: EditorStatus): void => {};
  onLeaveAllowed: (requestId: number) => void = (_requestId: number): void => {};
  onLeaveCancelled: (requestId: number) => void = (_requestId: number): void => {};
  onVerify: (account: AgentAccountInfo) => Promise<AgentAccountValidation> =
    async (_account: AgentAccountInfo): Promise<AgentAccountValidation> => {
      throw new Error('请先连接一台 SSH 机器，再验证模型配置');
    };

  @State private items: AgentAccountInfo[] = [];
  @State private loaded: boolean = false;
  @State private codexEditor: EditorStatus = { dirty: false, busy: false };
  @State private codexLogin: CodexLoginState = { status: 'idle', verificationUri: '', userCode: '', expiresAt: 0, message: '', accountId: '' };
  private stopAccounts: (() => void) | undefined = undefined;
  private stopLogin: (() => void) | undefined = undefined;
  private refreshRequest: number = 0;
  private appliedConfigurationRequest: string = '';
  @State @Watch('reportEditorState') private page: string = 'list';
  @State private selectedId: string = '';
  @State private requestedCredentialId: string = '';
  private detailOrigin: string = 'list';
  private listScroller: Scroller = new Scroller();
  private catalogScroller: Scroller = new Scroller();
  @State @Watch('reportEditorState') private provider: AgentProvider = DEFAULT_AGENT_PROVIDER;
  @State @Watch('reportEditorState') private baseUrl: string = defaultAgentBaseUrl(DEFAULT_AGENT_PROVIDER);
  @State @Watch('reportEditorState') private config: AgentProviderConfig = defaultAgentProviderConfig(DEFAULT_AGENT_PROVIDER);
  @StorageProp('appAccentColor') private accent: string = '#355ADB';
  @StorageProp('appAccentContent') private accentContent: string = '#FFFFFF';
  @State private helpExpanded: boolean = false;
  @State private search: string = '';
  @State private configuredOnly: boolean = false;
  @State @Watch('reportEditorState') private apiKey: string = '';
  @State @Watch('reportEditorState') private busy: boolean = false;
  @State private error: string = '';
  @State private notice: string = '';
  @State private urlError: string = '';
  @State private keyError: string = '';
  @State private configError: string = '';
  @State private operation: string = '';
  @State private deleting: boolean = false;
  @StorageProp('workbenchForeground') @Watch('foregroundChanged') private foreground: boolean = true;
  private active: boolean = true;
  private restoringDraft: boolean = false;
  private original?: AgentAccountInfo;
  private editorScroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.active = true;
    AgentAccountRuntime.configure(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.codexLogin = AgentAccountRuntime.codexLoginStatus();
    this.stopAccounts = AgentAccountRuntime.subscribe((): void => { this.refreshAccounts(); });
    this.stopLogin = AgentAccountRuntime.subscribeCodexLogin((state: CodexLoginState): void => { if (this.active) this.codexLogin = state; });
    this.initialize(); this.reportEditorState();
  }
  aboutToDisappear(): void {
    this.keepDraft(); SettingsDrafts.flush();
    this.active = false; this.stopAccounts?.(); this.stopLogin?.(); this.stopAccounts = undefined; this.stopLogin = undefined; this.refreshRequest++; this.apiKey = ''; this.onEditorState({ dirty: false, busy: false });
  }
  private foregroundChanged(): void { if (this.foreground && this.loaded) { this.applyConfigurationRequest(); this.refreshAccounts(); } }
  private applyConfigurationRequest(): void {
    if (!this.configurationRequest) { this.appliedConfigurationRequest = ''; return; }
    if (!this.active || !this.foreground || !this.loaded || this.busy || !this.configurationRequest) return;
    const payload = this.configurationRequest;
    if (payload === this.appliedConfigurationRequest) return;
    try {
      const request = JSON.parse(payload) as ConfigurationInteraction;
      if (request.kind !== 'modelAccount' && request.kind !== 'modelLogin') return;
      const account = request.accountId ? this.items.find((item: AgentAccountInfo) => item.id === request.accountId) : undefined;
      const provider = request.provider ?? account?.provider;
      if (request.accountId && !account && !provider) throw new Error('模型配置已变化，请重新选择供应商');
      if (request.kind === 'modelLogin') {
        if (provider && provider !== 'openai' && provider !== 'openai-codex') throw new Error('请选择支持 ChatGPT 登录的供应商');
        this.open(provider === 'openai' ? 'openai-chatgpt' : 'openai-codex');
      } else if (provider) {
        if (!validAgentProvider(provider) || provider === 'openai-codex') throw new Error('请选择 API Key 供应商');
        this.open(provider, account?.id);
        this.selectedId = request.accountId ?? this.selectedId;
        if (request.baseUrl !== undefined) this.baseUrl = request.baseUrl;
        if (request.config !== undefined) this.config = copyAgentProviderConfig(request.config);
        this.requestedCredentialId = request.credentialId ?? '';
        this.notice = this.requestedCredentialId ? '将使用已保存的凭据；确认服务地址后保存。' : '';
        this.reportEditorState();
      } else this.openCatalog();
    } catch (error) { this.error = (error as Error).message || '配置请求无效，请重新选择'; }
    this.appliedConfigurationRequest = payload; this.onConfigurationApplied(payload);
  }
  private profile(): AgentProviderProfile { return AGENT_PROVIDER_PROFILES.find((item: AgentProviderProfile) => item.id === this.provider)!; }
  private visibleProfiles(): AgentProviderProfile[] {
    const query = this.search.trim().toLowerCase();
    return AGENT_PROVIDER_PROFILES.filter((profile: AgentProviderProfile) =>
      profile.id !== 'openai-codex' && (!this.configuredOnly || this.configured(profile.id) !== undefined) &&
      (!query || (profile.id + ' ' + profile.label).toLowerCase().includes(query)))
      .sort((a: AgentProviderProfile, b: AgentProviderProfile) => Number(this.configured(b.id) !== undefined) - Number(this.configured(a.id) !== undefined));
  }
  private configured(provider: string): AgentAccountInfo | undefined {
    return this.items.find((item: AgentAccountInfo) => item.provider === provider);
  }
  private providerStatus(provider: string): string {
    const account = this.configured(provider);
    return account ? (account.validation === 'failed' ? '验证未通过' : '已配置') : '未配置';
  }
  private selected(): AgentAccountInfo | undefined { return this.items.find((item: AgentAccountInfo) => item.id === this.selectedId); }
  private input(): AgentAccountInput {
    return { id: this.selectedId, provider: this.provider, baseUrl: this.baseUrl, config: copyAgentProviderConfig(this.config) };
  }
  private editorStatus(): EditorStatus {
    return { dirty: (this.page === 'codex' || this.page === 'chatgpt') ? this.codexEditor.dirty : this.page === 'detail' && agentAccountDirty(this.input(), this.original, this.apiKey.length > 0 || !!this.requestedCredentialId && this.requestedCredentialId !== this.original?.credentialId),
      busy: this.busy || ((this.page === 'codex' || this.page === 'chatgpt') && this.codexEditor.busy) };
  }
  private reportEditorState(): void { if (this.active) { this.keepDraft(); this.onEditorState(this.editorStatus()); } }
  private draftKey(): string { return 'accounts/draft/' + this.selectedId; }
  private keepDraft(): void {
    if (!this.active || !this.loaded || this.busy || this.restoringDraft) return;
    SettingsDrafts.put('accounts/location', JSON.stringify({ page: this.page, provider: this.provider, selectedId: this.selectedId } as AccountDraftLocation));
    if (this.page !== 'detail') return;
    if (!this.editorStatus().dirty) { SettingsDrafts.remove(this.draftKey()); return; }
    const draft: AccountDraft = { provider: this.provider, selectedId: this.selectedId, baseUrl: this.baseUrl,
      config: this.config, apiKey: this.apiKey, requestedCredentialId: this.requestedCredentialId, original: this.original };
    SettingsDrafts.put(this.draftKey(), JSON.stringify(draft));
  }
  private restoreLocation(): void {
    const location = SettingsDrafts.read<AccountDraftLocation>('accounts/location');
    if (!location || this.configurationRequest) return;
    if (location.page === 'detail') this.open(location.provider, location.selectedId);
    else if (location.page === 'codex' || location.page === 'chatgpt') this.open(location.page === 'codex' ? 'openai-codex' : 'openai-chatgpt');
  }
  private discardDraft(): void {
    SettingsDrafts.remove(this.draftKey());
    this.restoringDraft = true; this.open(this.provider, this.selectedId); this.restoringDraft = false;
  }
  private dismissKeyboard(): void {
    try { this.getUIContext().getFocusController().clearFocus(); inputMethod.getController().stopInputSession().catch(() => {}); } catch (_) {}
  }
  private requestLeave(): void { this.tryLeave(this.leaveRequest, ''); }
  private onBackRequest(): void { this.back(); }
  private back(): void { this.tryLeave(0, ''); }
  private tryLeave(requestId: number, target: string): void {
    if (this.editorStatus().busy) { if (requestId > 0) this.onLeaveCancelled(requestId); return; }
    this.dismissKeyboard(); this.keepDraft(); SettingsDrafts.flush();
    if (requestId > 0) this.onLeaveAllowed(requestId);
    else if (target) this.open(target);
    else this.performBack();
  }
  private performBack(): void {
    if (this.busy) return;
    if (this.page === 'list') { this.onClose(); return; }
    this.keepDraft(); this.restoringDraft = true;
    this.page = this.page === 'catalog' ? 'list' : this.detailOrigin; this.selectedId = ''; this.apiKey = '';
    this.error = ''; this.notice = ''; this.deleting = false; this.restoringDraft = false; this.reportEditorState();
  }
  private async initialize(): Promise<void> {
    const request = ++this.refreshRequest;
    this.busy = true; this.error = '';
    try {
      const items = await ApplicationConfiguration.manager().listAccounts();
      if (!this.active || request !== this.refreshRequest) return;
      this.items = items; this.loaded = true; this.restoreLocation();
    } catch (error) {
      if (this.active && request === this.refreshRequest) this.error = (error as Error).message || '模型配置暂时无法读取，请重试';
    } finally { this.busy = false; this.applyConfigurationRequest(); }
  }
  private open(target: string, accountId?: string): void {
    this.keepDraft();
    if (this.page === 'list' || this.page === 'catalog') this.detailOrigin = this.page;
    if (target === 'openai-codex') { this.page = 'codex'; this.apiKey = ''; this.error = ''; this.notice = ''; this.reportEditorState(); return; }
    if (target === 'openai-chatgpt' || (target === 'openai' && this.configured('openai')?.authType === 'oauth')) {
      this.page = 'chatgpt'; this.apiKey = ''; this.error = ''; this.notice = ''; this.reportEditorState(); return;
    }
    if (!validAgentProvider(target)) return;
    const provider = target as AgentProvider;
    const changedProvider = this.page !== 'list' && provider !== this.provider;
    const item = accountId ? this.items.find((account: AgentAccountInfo) => account.id === accountId && account.provider === provider) : this.configured(provider);
    this.restoringDraft = true; this.original = item;
    this.apiKey = ''; this.error = ''; this.notice = ''; this.deleting = false;
    this.requestedCredentialId = '';
    this.urlError = ''; this.keyError = ''; this.configError = ''; this.helpExpanded = false;
    this.selectedId = item?.id ?? accountId ?? 'provider-' + provider;
    this.provider = provider;
    this.baseUrl = item?.baseUrl ?? defaultAgentBaseUrl(provider);
    this.config = item ? copyAgentProviderConfig(item.config) : defaultAgentProviderConfig(provider);
    this.page = 'detail';
    const draft = SettingsDrafts.read<AccountDraft>(this.draftKey());
    if (draft) {
      this.baseUrl = draft.baseUrl; this.config = draft.config; this.apiKey = draft.apiKey;
      this.requestedCredentialId = draft.requestedCredentialId; this.original = draft.original;
    }
    this.restoringDraft = false; this.reportEditorState();
    if (changedProvider) this.editorScroller.scrollEdge(Edge.Top);
  }
  private async refreshAccounts(): Promise<void> {
    const request = ++this.refreshRequest;
    try {
      const items = await ApplicationConfiguration.manager().listAccounts();
      if (!this.active || request !== this.refreshRequest) return;
      this.items = items; this.loaded = true; this.onChanged();
    } catch (_) { if (this.active && request === this.refreshRequest) this.error = '账号状态暂时无法读取，请重试。'; }
  }
  private codexChanged(): void { this.refreshAccounts(); }
  private showCodexCard(): boolean {
    if (this.page !== 'catalog') return this.configured('openai-codex') !== undefined;
    const query = this.search.trim().toLowerCase();
    return (!this.configuredOnly || !!this.configured('openai-codex')) &&
      (!query || ('openai codex chatgpt 登录授权').includes(query));
  }
  private codexStatus(): string {
    if (this.configured('openai-codex')) return '已登录 ChatGPT';
    return codexLoginPending(this.codexLogin) ? codexLoginLabel(this.codexLogin) : '未登录';
  }
  private async readSavedKey(): Promise<string> {
    const account = this.selected();
    if (!account || account.authType === 'oauth') throw new Error('请重新选择 API Key 账号');
    let value = await AgentAccountRuntime.store().readKey(account.id, false);
    try {
      const fresh = (await AgentAccountRuntime.store().list()).find((item: AgentAccountInfo): boolean => item.id === account.id);
      if (!fresh || fresh.updatedAt !== account.updatedAt || fresh.credentialId !== account.credentialId) throw new Error('配置已变化，请重新读取');
      return value;
    } finally { value = ''; }
  }
  private canKeepKey(): boolean {
    return agentCanKeepKey(this.input(), this.selected());
  }
  private canSave(): boolean {
    return this.loaded && validAgentProvider(this.provider) &&
      (this.canKeepKey() || this.apiKey.trim().length > 0 || !!this.requestedCredentialId);
  }
  private validateFields(): boolean {
    this.urlError = ''; this.configError = ''; this.keyError = '';
    try { normalizeAgentAccountBaseUrl(this.provider, this.baseUrl); }
    catch (error) { this.urlError = (error as Error).message; }
    try { normalizeAgentProviderConfig(this.provider, this.config); }
    catch (error) { this.configError = (error as Error).message; }
    return !this.urlError && !this.configError;
  }
  private async save(): Promise<void> {
    if (this.busy || !this.canSave()) return;
    this.error = ''; this.notice = '';
    if (!this.validateFields()) return;
    if (this.selected()?.updatedAt !== this.original?.updatedAt) { this.error = '配置已在其他位置更新，草稿已保留。放弃草稿可载入最新配置。'; return; }
    this.keepDraft(); const input = this.input(); let key = this.apiKey.trim();
    this.busy = true; this.operation = 'save'; this.dismissKeyboard();
    try {
      const saved = await ApplicationConfiguration.manager().saveAccount(input, key, key ? undefined : this.requestedCredentialId || undefined, this.original?.updatedAt);
      SettingsDrafts.remove(this.draftKey()); await SettingsDrafts.flush();
      if (!this.active) return;
      this.items = this.items.filter((item: AgentAccountInfo) => item.id !== saved.id).concat([saved]);
      this.open(saved.provider); this.notice = '配置已保存'; this.onChanged();
    } catch (error) {
      if (this.active) {
        const message = (error as Error).message;
        if (message.includes('API Key')) this.keyError = message;
        else this.error = message || '保存失败，请重试';
      }
    }
    finally { key = ''; this.busy = false; this.operation = ''; }
  }
  private async verify(): Promise<void> {
    const account = this.selected();
    if (!account || this.busy || this.editorStatus().dirty ||
      !validAgentProvider(account.provider) || !agentSupportsValidation(account.provider)) return;
    this.busy = true; this.operation = 'verify'; this.error = ''; this.notice = ''; this.dismissKeyboard();
    try {
      const result = await ApplicationConfiguration.manager().verifyAccount(account.id, '', this.onVerify);
      if (!this.active) return;
      this.items = await ApplicationConfiguration.manager().listAccounts(); this.onChanged();
      this.notice = result === 'verified' ? '已读取供应商模型列表。模型调用权限与额度以实际运行结果为准。' : '';
      this.error = result === 'failed' ? '验证未通过，请检查 API Key、服务地址与模型权限。' : '';
    } catch (error) { if (this.active) this.error = (error as Error).message; }
    finally { this.busy = false; this.operation = ''; }
  }
  private async remove(): Promise<void> {
    if (this.busy) return;
    this.busy = true; this.operation = 'remove'; this.error = ''; this.notice = ''; const id = this.selectedId;
    try {
      await ApplicationConfiguration.manager().removeAccount(id, this.selected()?.updatedAt);
      SettingsDrafts.remove(this.draftKey()); await SettingsDrafts.flush();
      if (!this.active) return;
      this.items = this.items.filter((item: AgentAccountInfo) => item.id !== id);
      this.open(this.provider); this.notice = '配置已清除，可以重新配置。'; this.onDeleted(id); this.onChanged();
    } catch (error) { if (this.active) this.error = (error as Error).message; }
    finally { this.busy = false; this.operation = ''; }
  }

  // Read eligibility inside Button's observed update, not as a captured initial Boolean.
  @Builder private action(id: string, label: string, action: () => void, icon: string = '', enabled: () => boolean = (): boolean => true) {
    Button({ type: ButtonType.Normal }) {
      if (icon) ActionLabel({ label, icon, textSize: 13 })
      else Text(label).fontSize(14).fontColor($r('app.color.text_primary'))
    }.id(id).height(44).width('100%').borderRadius(8).accessibilityText(label)
      .backgroundColor($r('app.color.component_inset')).fontColor($r('app.color.text_primary'))
      .enabled(enabled() && !this.busy).onClick(action)
  }
  private displayedProfiles(): AgentProviderProfile[] {
    return this.page === 'catalog' ? this.visibleProfiles() : AGENT_PROVIDER_PROFILES.filter((item: AgentProviderProfile) => item.id !== 'openai-codex' && this.configured(item.id) !== undefined);
  }
  private openCatalog(): void {
    if (!this.loaded || this.busy) return;
    this.keepDraft(); this.search = ''; this.configuredOnly = false; this.page = 'catalog'; this.reportEditorState();
  }
  @Builder private providerRow(profile: AgentProviderProfile) {
    SettingsRow({ rowId: 'agent-provider-' + profile.id, provider: profile.id, title: profile.label,
      description: profile.id === 'openai' ? this.configured(profile.id)?.authType === 'oauth' ? 'ChatGPT 账号' : 'API Key / ChatGPT' : 'API Key',
      status: this.providerStatus(profile.id), tone: this.configured(profile.id)?.validation === 'failed' ? 'warning' : 'neutral',
      available: this.loaded && !this.busy, onOpen: (): void => this.tryLeave(0, profile.id) })
  }
  @Builder private codexRow() {
    SettingsRow({ rowId: 'agent-provider-openai-codex', provider: 'openai-codex', title: 'OpenAI Codex',
      description: 'ChatGPT 账号', status: this.codexStatus(), available: this.loaded && !this.busy,
      onOpen: (): void => this.tryLeave(0, 'openai-codex') })
  }
  @Builder private providerList() {
    Column({ space: 16 }) {
      if (this.page === 'catalog') {
        TextInput({ text: this.search, placeholder: '搜索名称，例如 DeepSeek、OpenAI' }).id('agent-provider-search').height(44).maxLength(100).fontSize(13)
          .backgroundColor($r('app.color.panel_background')).fontColor($r('app.color.text_primary')).borderRadius(10)
          .onChange((value: string) => { this.search = value; })
        Text('支持 ChatGPT 登录与 ' + AGENT_PROVIDER_PROFILES.filter((profile: AgentProviderProfile) => profile.id !== 'openai-codex').length + ' 家 API Key 服务').fontSize(12).fontColor($r('app.color.text_muted'))
      } else if (this.items.length > 0) {
        Text('已配置 · ' + this.items.length).fontSize(12).fontColor($r('app.color.text_secondary'))
      }
      if (this.error) {
        Text(this.error).fontSize(12).fontColor($r('app.color.error_color'))
        this.action('agent-providers-retry', '重新读取', () => this.initialize(), 'refresh')
      }
      if (this.loaded && this.displayedProfiles().length === 0 && !this.showCodexCard()) {
        Column({ space: 10 }) {
          WorkbenchIcon({ name: this.page === 'catalog' ? 'search' : 'agent', iconSize: 28 })
          Text(this.page === 'catalog' ? '没有找到匹配的模型服务' : '添加你的第一个模型服务').fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text(this.page === 'catalog' ? '试试其他名称或供应商标识。' : '配置 API Key 或登录 ChatGPT 后，即可在会话中选择对应模型。').fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
          if (this.page === 'list') {
            Button('添加服务', { type: ButtonType.Normal }).height(44).padding({ left: 16, right: 16 }).borderRadius(9)
              .backgroundColor(this.accent).fontColor(this.accentContent).fontSize(13).onClick(() => this.openCatalog())
          }
        }.width('100%').padding({ top: 28, bottom: 28 }).alignItems(HorizontalAlign.Start)
      }
      Column() {
        if (this.showCodexCard()) this.codexRow()
        ForEach(this.displayedProfiles(), (profile: AgentProviderProfile) => {
          this.providerRow(profile)
        }, (profile: AgentProviderProfile) => profile.id)
      }.id('agent-provider-list').width('100%').border({ width: { top: 0.5 }, color: $r('app.color.settings_divider') })
    }.width('100%').padding({ left: 20, right: 20, bottom: 24 }).alignItems(HorizontalAlign.Start)
  }
  @Builder private authenticationFields() {
    if (this.selected() && this.selected()?.authType !== 'oauth') {
      SavedSecretView({ viewId: 'agent-account-saved-key', label: 'API Key / Token',
        identity: JSON.stringify([this.selectedId, this.selected()?.credentialId, this.selected()?.updatedAt]), available: !this.busy,
        load: (): Promise<string> => this.readSavedKey() })
    }
    FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'agent-account-key', identity: this.provider, label: 'API Key / Token',
      value: this.apiKey, placeholder: this.canKeepKey() ? '输入新 Key 以替换' : '输入 API Key 或 Token',
      secret: true, limit: 16384, editable: !this.busy,
      helper: this.canKeepKey() ? '留空即可保留已保存的 Key' : this.selected() ? '连接配置已改变，请重新填写 Key' : '',
      error: this.keyError, onChange: (value: string): void => { this.apiKey = value; this.keyError = ''; this.notice = ''; } })
  }
  @Builder private help() {
    Column({ space: ComponentMetrics.spaceSm }) {
      FormAction({ actionId: 'agent-account-help', label: '凭据与验证说明', quiet: true,
        icon: this.helpExpanded ? 'chevron-down' : 'chevron-right',
        onAction: (): void => { this.helpExpanded = !this.helpExpanded; } })
      if (this.helpExpanded) {
        Text(agentProviderHint(this.provider)).id('agent-account-key-hint')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        if (this.profile().baseUrlHint) {
          Text(this.profile().baseUrlHint).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        }
        Text('Key 加密保存在手机。更换服务地址或连接配置时，需要重新填写 Key。')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        Text(agentSupportsValidation(this.provider) ? '验证时，Key 经 SSH 交给当前远端，仅用于读取模型列表。实际调用权限与额度以运行结果为准。' : '此服务不提供模型列表验证，保存后可在会话中选择模型使用。')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private editor() {
    if (this.provider === 'openai') {
      FormAction({ actionId: 'openai-use-chatgpt', label: '使用 ChatGPT 登录', icon: 'link', available: !this.busy,
        onAction: (): void => this.tryLeave(0, 'openai-chatgpt') })
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
    }
    this.authenticationFields()
    Column({ space: ComponentMetrics.spaceXs }) {
      FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'agent-account-base-url', label: this.profile().baseUrlRequired ? '服务地址 · 必填' : '服务地址',
        value: this.baseUrl, placeholder: this.profile().baseUrlRequired ? '填写服务资源端点' : '留空使用供应商默认地址',
        error: this.urlError, editable: !this.busy,
        onChange: (value: string): void => { this.baseUrl = value; this.urlError = ''; this.notice = ''; } })
      if (this.baseUrl !== defaultAgentBaseUrl(this.provider)) {
        FormAction({ actionId: 'agent-account-reset-url', label: '恢复默认地址', quiet: true,
          available: !this.busy,
          onAction: (): void => { this.baseUrl = defaultAgentBaseUrl(this.provider); this.urlError = ''; this.notice = ''; } })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
    ForEach(this.profile().configFields, (field: AgentProviderConfigField) => {
      FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'agent-account-config-' + field.key, label: field.label + (field.required ? ' · 必填' : ''),
        value: agentConfigValue(this.config, field.key), placeholder: field.placeholder, limit: 256,
        error: this.configError.includes(field.label) ? this.configError : '', editable: !this.busy,
        onChange: (value: string): void => { this.config = withAgentConfigValue(this.config, field.key, value); this.configError = ''; this.notice = ''; } })
    }, (field: AgentProviderConfigField) => this.provider + '-' + field.key)
    Column({ space: ComponentMetrics.spaceSm }) {
      Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap,
        space: { main: LengthMetrics.vp(ComponentMetrics.spaceSm), cross: LengthMetrics.vp(ComponentMetrics.spaceSm) } }) {
        FormAction({ actionId: 'agent-account-save', label: this.operation === 'save' ? '正在保存' : '保存', primary: true,
          available: !this.busy && this.canSave() && (this.editorStatus().dirty || !this.selected()),
          busy: this.operation === 'save', onAction: (): void => { this.save(); } })
        if (agentSupportsValidation(this.provider)) {
          FormAction({ actionId: 'agent-account-verify', label: this.operation === 'verify' ? '正在验证' : '验证连接',
            available: !!this.selected() && !!this.verificationHost && !this.busy && !this.editorStatus().dirty,
            busy: this.operation === 'verify', onAction: (): void => { this.verify(); } })
        }
      }.width('100%')
      if (this.editorStatus().dirty) {
        Row({ space: ComponentMetrics.spaceSm }) {
          Text('草稿自动保留，保存后生效').fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          FormAction({ actionId: 'agent-account-discard-draft', label: '放弃草稿', quiet: true, available: !this.busy, onAction: (): void => this.discardDraft() })
        }.width('100%')
      }
      if (this.selected() && !this.editorStatus().dirty && !this.notice && !this.error) {
        Text(agentValidationLabel(this.selected()!)).id('agent-account-validation')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
          .fontColor(this.selected()?.validation === 'failed' ? $r('app.color.error_color') : $r('app.color.text_secondary'))
      }
      if (agentSupportsValidation(this.provider)) {
        Text(this.verificationHost ? '验证目标：' + this.verificationHost + (this.editorStatus().dirty ? ' · 请先保存修改' : '') : '连接 SSH 机器后可验证模型列表')
          .id('agent-account-validation-target').fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      }
      if (this.error) FormFeedback({ message: this.error, error: true }).id('agent-account-error')
      if (this.notice) FormFeedback({ message: this.notice }).id('agent-account-notice')
    }.width('100%').alignItems(HorizontalAlign.Start)
    Divider().strokeWidth(0.5).color($r('app.color.component_border'))
    this.help()
    if (this.selected()) {
      FormAction({ actionId: 'agent-account-delete', label: '清除本机配置', quiet: true, destructive: true,
        available: !this.busy, onAction: (): void => { this.deleting = !this.deleting; } })
      if (this.deleting) {
        Column({ space: ComponentMetrics.spaceSm }) {
          Text('清除手机上保存的凭据。正在远端运行的任务不受影响，之后可重新添加此服务。')
            .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
          Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap,
            space: { main: LengthMetrics.vp(ComponentMetrics.spaceSm), cross: LengthMetrics.vp(ComponentMetrics.spaceSm) } }) {
            FormAction({ label: '取消', actionId: 'agent-account-delete-cancel', available: !this.busy,
              onAction: (): void => { this.deleting = false; } })
            FormAction({ label: this.operation === 'remove' ? '正在清除' : '确认清除', actionId: 'agent-account-delete-confirm', destructive: true,
              available: !this.busy, busy: this.operation === 'remove', onAction: (): void => { this.remove(); } })
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
    }
  }
  @Builder private content() {
    Scroll(this.editorScroller) {
      Column({ space: ComponentMetrics.spaceLg }) {
        this.editor()
      }.width('100%')
        .padding({ left: ComponentMetrics.pageInset, right: ComponentMetrics.pageInset,
          top: ComponentMetrics.spaceSm, bottom: ComponentMetrics.spaceSection }).alignItems(HorizontalAlign.Start)
    }.layoutWeight(1).height('100%').align(Alignment.TopStart)
  }
  build() {
    Column() {
      SettingsHeader({ title: this.page === 'catalog' ? '添加模型服务' : this.page === 'chatgpt' ? 'OpenAI · ChatGPT' : this.page === 'codex' ? 'OpenAI Codex' : this.page === 'detail' ? agentProviderLabel(this.provider) : '模型服务',
        provider: this.page === 'detail' ? this.provider : this.page === 'chatgpt' ? 'openai' : this.page === 'codex' ? 'openai-codex' : '',
        backLabel: this.page === 'list' ? '设置' : '模型服务',
        backVisible: this.rootBackVisible || this.page !== 'list', actionEnabled: !this.editorStatus().busy,
        actionLabel: this.page === 'list' ? '添加' : '', actionId: 'agent-provider-add', onBack: () => this.back(), onAction: () => this.openCatalog() })

      if ((this.page === 'codex' || this.page === 'chatgpt') && this.error) {
        Row({ space: 8 }) {
          Text(this.error).fontSize(12).fontColor($r('app.color.error_color')).layoutWeight(1)
          Button('重试', { type: ButtonType.Normal }).height(44).backgroundColor(Color.Transparent).fontColor(this.accent)
            .onClick(() => { this.error = ''; this.refreshAccounts(); })
        }.width('100%').padding({ left: 20, right: 20 })
      }
      Row() {
        Scroll(this.page === 'catalog' ? this.catalogScroller : this.listScroller) { this.providerList() }.id('agent-providers-list').width('100%').height('100%')
          .visibility(this.page !== 'detail' && this.page !== 'codex' && this.page !== 'chatgpt' ? Visibility.Visible : Visibility.None).align(Alignment.TopStart)
        if (this.page === 'detail') this.content()
        CodexAccountPanel({ publicApi: this.page === 'chatgpt', accounts: this.items, hosts: this.hosts,
          onEditorState: (status: EditorStatus): void => { this.codexEditor = status; this.reportEditorState(); },
          onChanged: (): void => this.codexChanged(), onDeleted: (id: string): void => this.onDeleted(id) })
          .width((this.page === 'codex' || this.page === 'chatgpt') ? '100%' : 0).height('100%').visibility((this.page === 'codex' || this.page === 'chatgpt') ? Visibility.Visible : Visibility.None)
      }.width('100%').layoutWeight(1).alignItems(VerticalAlign.Top)
    }.id('agent-accounts-page').width('100%').height('100%').backgroundColor($r('app.color.settings_background'))
  }
}
