import { localized } from '../../../shared/i18n/Localization';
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
import { agentProviderProfiles, AgentProviderProfile, AgentProviderConfigField } from '../../../core/agent/AgentProviderCatalog';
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
  @StorageProp('appLanguageRevision') private appLanguageRevision: number = 0;
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }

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
      throw new Error(this.localized($r('app.string.settings_connect_an_ssh_machine_before_verifying_model_settings_122')));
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
      if (request.accountId && !account && !provider) throw new Error(this.localized($r('app.string.settings_model_settings_changed_select_the_provider_again_123')));
      if (request.kind === 'modelLogin') {
        if (provider && provider !== 'openai' && provider !== 'openai-codex') throw new Error(this.localized($r('app.string.settings_select_a_provider_that_supports_chatgpt_sign_in_124')));
        this.open(provider === 'openai' ? 'openai-chatgpt' : 'openai-codex');
      } else if (provider) {
        if (!validAgentProvider(provider) || provider === 'openai-codex') throw new Error(this.localized($r('app.string.settings_select_an_api_key_provider_125')));
        this.open(provider, account?.id);
        this.selectedId = request.accountId ?? this.selectedId;
        if (request.baseUrl !== undefined) this.baseUrl = request.baseUrl;
        if (request.config !== undefined) this.config = copyAgentProviderConfig(request.config);
        this.requestedCredentialId = request.credentialId ?? '';
        this.notice = this.requestedCredentialId ? this.localized($r('app.string.settings_saved_credentials_will_be_used_confirm_the_service_url_then_save_126')) : '';
        this.reportEditorState();
      } else this.openCatalog();
    } catch (error) { this.error = (error as Error).message || this.localized($r('app.string.settings_invalid_configuration_request_select_again_127')); }
    this.appliedConfigurationRequest = payload; this.onConfigurationApplied(payload);
  }
  private providerLabel(id: string): string { this.appLanguageRevision; return agentProviderProfiles().find((profile: AgentProviderProfile): boolean => profile.id === id)?.label ?? id; }
  private providerHint(): string { this.appLanguageRevision; return agentProviderHint(this.provider); }
  private validationLabel(): string { this.appLanguageRevision; return agentValidationLabel(this.selected()!); }
  private configField(field: AgentProviderConfigField): AgentProviderConfigField { this.appLanguageRevision; return this.profile().configFields.find((item: AgentProviderConfigField): boolean => item.key === field.key) ?? field; }
  private profile(): AgentProviderProfile { this.appLanguageRevision; return agentProviderProfiles().find((item: AgentProviderProfile) => item.id === this.provider)!; }
  private visibleProfiles(): AgentProviderProfile[] {
    this.appLanguageRevision;
    const query = this.search.trim().toLowerCase();
    return agentProviderProfiles().filter((profile: AgentProviderProfile) =>
      profile.id !== 'openai-codex' && (!this.configuredOnly || this.configured(profile.id) !== undefined) &&
      (!query || (profile.id + ' ' + profile.label).toLowerCase().includes(query)))
      .sort((a: AgentProviderProfile, b: AgentProviderProfile) => Number(this.configured(b.id) !== undefined) - Number(this.configured(a.id) !== undefined));
  }
  private configured(provider: string): AgentAccountInfo | undefined {
    return this.items.find((item: AgentAccountInfo) => item.provider === provider);
  }
  private providerStatus(provider: string): string {
    const account = this.configured(provider);
    return account ? (account.validation === 'failed' ? this.localized($r('app.string.settings_verification_failed_128')) : this.localized($r('app.string.settings_configured_129'))) : this.localized($r('app.string.settings_not_configured_130'));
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
      if (this.active && request === this.refreshRequest) this.error = (error as Error).message || this.localized($r('app.string.settings_cannot_read_model_settings_right_now_try_again_131'));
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
    } catch (_) { if (this.active && request === this.refreshRequest) this.error = this.localized($r('app.string.settings_cannot_read_account_status_right_now_try_again_132')); }
  }
  private codexChanged(): void { this.refreshAccounts(); }
  private showCodexCard(): boolean {
    if (this.page !== 'catalog') return this.configured('openai-codex') !== undefined;
    const query = this.search.trim().toLowerCase();
    return (!this.configuredOnly || !!this.configured('openai-codex')) &&
      (!query || (this.localized($r('app.string.settings_openai_codex_chatgpt_sign_in_authorization_133'))).includes(query));
  }
  private codexStatus(): string {
    if (this.configured('openai-codex')) return this.localized($r('app.string.settings_signed_in_to_chatgpt_3'));
    return codexLoginPending(this.codexLogin) ? codexLoginLabel(this.codexLogin) : this.localized($r('app.string.settings_not_signed_in_134'));
  }
  private async readSavedKey(): Promise<string> {
    const account = this.selected();
    if (!account || account.authType === 'oauth') throw new Error(this.localized($r('app.string.settings_select_the_api_key_account_again_135')));
    let value = await AgentAccountRuntime.store().readKey(account.id, false);
    try {
      const fresh = (await AgentAccountRuntime.store().list()).find((item: AgentAccountInfo): boolean => item.id === account.id);
      if (!fresh || fresh.updatedAt !== account.updatedAt || fresh.credentialId !== account.credentialId) throw new Error(this.localized($r('app.string.settings_configuration_changed_reload_it_136')));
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
    if (this.selected()?.updatedAt !== this.original?.updatedAt) { this.error = this.localized($r('app.string.settings_configuration_was_updated_elsewhere_your_draft_is_preserved_disca_137')); return; }
    this.keepDraft(); const input = this.input(); let key = this.apiKey.trim();
    this.busy = true; this.operation = 'save'; this.dismissKeyboard();
    try {
      const saved = await ApplicationConfiguration.manager().saveAccount(input, key, key ? undefined : this.requestedCredentialId || undefined, this.original?.updatedAt);
      SettingsDrafts.remove(this.draftKey()); await SettingsDrafts.flush();
      if (!this.active) return;
      this.items = this.items.filter((item: AgentAccountInfo) => item.id !== saved.id).concat([saved]);
      this.open(saved.provider); this.notice = this.localized($r('app.string.settings_configuration_saved_138')); this.onChanged();
    } catch (error) {
      if (this.active) {
        const message = (error as Error).message;
        if (message.includes('API Key')) this.keyError = message;
        else this.error = message || this.localized($r('app.string.settings_could_not_save_try_again_139'));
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
      this.notice = result === 'verified' ? this.localized($r('app.string.settings_provider_model_list_loaded_actual_model_access_and_quota_depend_o_140')) : '';
      this.error = result === 'failed' ? this.localized($r('app.string.settings_verification_failed_check_the_api_key_service_url_and_model_permi_141')) : '';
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
      this.open(this.provider); this.notice = this.localized($r('app.string.settings_configuration_cleared_you_can_configure_it_again_142')); this.onDeleted(id); this.onChanged();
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
    this.appLanguageRevision;
    return this.page === 'catalog' ? this.visibleProfiles() : agentProviderProfiles().filter((item: AgentProviderProfile) => item.id !== 'openai-codex' && this.configured(item.id) !== undefined);
  }
  private openCatalog(): void {
    if (!this.loaded || this.busy) return;
    this.keepDraft(); this.search = ''; this.configuredOnly = false; this.page = 'catalog'; this.reportEditorState();
  }
  @Builder private providerRow(profile: AgentProviderProfile) {
    SettingsRow({ rowId: 'agent-provider-' + profile.id, provider: profile.id, title: this.providerLabel(profile.id),
      description: profile.id === 'openai' ? this.configured(profile.id)?.authType === 'oauth' ? this.localized($r('app.string.settings_chatgpt_account_143')) : 'API Key / ChatGPT' : 'API Key',
      status: this.providerStatus(profile.id), tone: this.configured(profile.id)?.validation === 'failed' ? 'warning' : 'neutral',
      available: this.loaded && !this.busy, onOpen: (): void => this.tryLeave(0, profile.id) })
  }
  @Builder private codexRow() {
    SettingsRow({ rowId: 'agent-provider-openai-codex', provider: 'openai-codex', title: 'OpenAI Codex',
      description: this.localized($r('app.string.settings_chatgpt_account_143')), status: this.codexStatus(), available: this.loaded && !this.busy,
      onOpen: (): void => this.tryLeave(0, 'openai-codex') })
  }
  @Builder private providerList() {
    Column({ space: 16 }) {
      if (this.page === 'catalog') {
        TextInput({ text: this.search, placeholder: this.localized($r('app.string.settings_search_by_name_such_as_deepseek_or_openai_144')) }).id('agent-provider-search').height(44).maxLength(100).fontSize(13)
          .backgroundColor($r('app.color.panel_background')).fontColor($r('app.color.text_primary')).borderRadius(10)
          .onChange((value: string) => { this.search = value; })
        Text(this.localized($r('app.string.settings_provider_count'), agentProviderProfiles().filter((profile: AgentProviderProfile) => profile.id !== 'openai-codex').length)).fontSize(12).fontColor($r('app.color.text_muted'))
      } else if (this.items.length > 0) {
        Text(this.localized($r('app.string.settings_configured_count'), this.items.length)).fontSize(12).fontColor($r('app.color.text_secondary'))
      }
      if (this.error) {
        Text(this.error).fontSize(12).fontColor($r('app.color.error_color'))
        this.action('agent-providers-retry', this.localized($r('app.string.settings_reload_148')), () => this.initialize(), 'refresh')
      }
      if (this.loaded && this.displayedProfiles().length === 0 && !this.showCodexCard()) {
        Column({ space: 10 }) {
          WorkbenchIcon({ name: this.page === 'catalog' ? 'search' : 'agent', iconSize: 28 })
          Text(this.page === 'catalog' ? this.localized($r('app.string.settings_no_matching_model_services_149')) : this.localized($r('app.string.settings_add_your_first_model_service_150'))).fontSize(15).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
          Text(this.page === 'catalog' ? this.localized($r('app.string.settings_try_another_name_or_provider_identifier_151')) : this.localized($r('app.string.settings_configure_an_api_key_or_sign_in_to_chatgpt_to_select_its_models_i_152'))).fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
          if (this.page === 'list') {
            Button(this.localized($r('app.string.settings_add_service_153')), { type: ButtonType.Normal }).height(44).padding({ left: 16, right: 16 }).borderRadius(9)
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
      SavedSecretView({ viewId: 'agent-account-saved-key', label: this.localized($r('app.string.settings_api_key_or_token')),
        identity: JSON.stringify([this.selectedId, this.selected()?.credentialId, this.selected()?.updatedAt]), available: !this.busy,
        load: (): Promise<string> => this.readSavedKey() })
    }
    FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'agent-account-key', identity: this.provider, label: this.localized($r('app.string.settings_api_key_or_token')),
      value: this.apiKey, placeholder: this.canKeepKey() ? this.localized($r('app.string.settings_enter_a_new_key_to_replace_the_saved_key_154')) : this.localized($r('app.string.settings_enter_an_api_key_or_token_155')),
      secret: true, limit: 16384, editable: !this.busy,
      helper: this.canKeepKey() ? this.localized($r('app.string.settings_leave_blank_to_keep_the_saved_key_156')) : this.selected() ? this.localized($r('app.string.settings_connection_settings_changed_enter_the_key_again_157')) : '',
      error: this.keyError, onChange: (value: string): void => { this.apiKey = value; this.keyError = ''; this.notice = ''; } })
  }
  @Builder private help() {
    Column({ space: ComponentMetrics.spaceSm }) {
      FormAction({ actionId: 'agent-account-help', label: this.localized($r('app.string.settings_credentials_verification_158')), quiet: true,
        icon: this.helpExpanded ? 'chevron-down' : 'chevron-right',
        onAction: (): void => { this.helpExpanded = !this.helpExpanded; } })
      if (this.helpExpanded) {
        Text(this.providerHint()).id('agent-account-key-hint')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        if (this.profile().baseUrlHint) {
          Text(this.profile().baseUrlHint).fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        }
        Text(this.localized($r('app.string.settings_keys_are_encrypted_on_your_phone_enter_the_key_again_when_changin_159')))
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
        Text(agentSupportsValidation(this.provider) ? this.localized($r('app.string.settings_during_verification_the_key_is_sent_over_ssh_to_the_current_remot_160')) : this.localized($r('app.string.settings_this_service_does_not_support_model_list_verification_save_it_the_161')))
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
  @Builder private editor() {
    if (this.provider === 'openai') {
      FormAction({ actionId: 'openai-use-chatgpt', label: this.localized($r('app.string.settings_sign_in_with_chatgpt_162')), icon: 'link', available: !this.busy,
        onAction: (): void => this.tryLeave(0, 'openai-chatgpt') })
      Divider().strokeWidth(0.5).color($r('app.color.component_border'))
    }
    this.authenticationFields()
    Column({ space: ComponentMetrics.spaceXs }) {
      FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'agent-account-base-url', label: this.profile().baseUrlRequired ? this.localized($r('app.string.settings_service_url_required_163')) : this.localized($r('app.string.settings_service_url_164')),
        value: this.baseUrl, placeholder: this.profile().baseUrlRequired ? this.localized($r('app.string.settings_enter_the_service_resource_endpoint_165')) : this.localized($r('app.string.settings_leave_blank_to_use_the_provider_default_166')),
        error: this.urlError, editable: !this.busy,
        onChange: (value: string): void => { this.baseUrl = value; this.urlError = ''; this.notice = ''; } })
      if (this.baseUrl !== defaultAgentBaseUrl(this.provider)) {
        FormAction({ actionId: 'agent-account-reset-url', label: this.localized($r('app.string.settings_restore_default_url_167')), quiet: true,
          available: !this.busy,
          onAction: (): void => { this.baseUrl = defaultAgentBaseUrl(this.provider); this.urlError = ''; this.notice = ''; } })
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
    ForEach(this.profile().configFields, (field: AgentProviderConfigField) => {
      FormField({ horizontal: this.viewportWidth >= ComponentMetrics.settingsInlineWidth, fieldId: 'agent-account-config-' + field.key, label: this.configField(field).label + (field.required ? this.localized($r('app.string.settings_required_168')) : ''),
        value: agentConfigValue(this.config, field.key), placeholder: this.configField(field).placeholder, limit: 256,
        error: this.configError.includes(field.label) ? this.configError : '', editable: !this.busy,
        onChange: (value: string): void => { this.config = withAgentConfigValue(this.config, field.key, value); this.configError = ''; this.notice = ''; } })
    }, (field: AgentProviderConfigField) => this.provider + '-' + field.key)
    Column({ space: ComponentMetrics.spaceSm }) {
      Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap,
        space: { main: LengthMetrics.vp(ComponentMetrics.spaceSm), cross: LengthMetrics.vp(ComponentMetrics.spaceSm) } }) {
        FormAction({ actionId: 'agent-account-save', label: this.operation === 'save' ? this.localized($r('app.string.settings_saving_169')) : this.localized($r('app.string.settings_save_170')), primary: true,
          available: !this.busy && this.canSave() && (this.editorStatus().dirty || !this.selected()),
          busy: this.operation === 'save', onAction: (): void => { this.save(); } })
        if (agentSupportsValidation(this.provider)) {
          FormAction({ actionId: 'agent-account-verify', label: this.operation === 'verify' ? this.localized($r('app.string.settings_verifying_171')) : this.localized($r('app.string.settings_verify_connection_172')),
            available: !!this.selected() && !!this.verificationHost && !this.busy && !this.editorStatus().dirty,
            busy: this.operation === 'verify', onAction: (): void => { this.verify(); } })
        }
      }.width('100%')
      if (this.editorStatus().dirty) {
        Row({ space: ComponentMetrics.spaceSm }) {
          Text(this.localized($r('app.string.settings_draft_preserved_automatically_takes_effect_after_saving_173'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          FormAction({ actionId: 'agent-account-discard-draft', label: this.localized($r('app.string.settings_discard_draft_174')), quiet: true, available: !this.busy, onAction: (): void => this.discardDraft() })
        }.width('100%')
      }
      if (this.selected() && !this.editorStatus().dirty && !this.notice && !this.error) {
        Text(this.validationLabel()).id('agent-account-validation')
          .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption)
          .fontColor(this.selected()?.validation === 'failed' ? $r('app.color.error_color') : $r('app.color.text_secondary'))
      }
      if (agentSupportsValidation(this.provider)) {
        Text(this.verificationHost ? this.localized($r('app.string.settings_verification_target_175')) + this.verificationHost + (this.editorStatus().dirty ? this.localized($r('app.string.settings_save_changes_first_176')) : '') : this.localized($r('app.string.settings_connect_an_ssh_machine_to_verify_the_model_list_177')))
          .id('agent-account-validation-target').fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
      }
      if (this.error) FormFeedback({ message: this.error, error: true }).id('agent-account-error')
      if (this.notice) FormFeedback({ message: this.notice }).id('agent-account-notice')
    }.width('100%').alignItems(HorizontalAlign.Start)
    Divider().strokeWidth(0.5).color($r('app.color.component_border'))
    this.help()
    if (this.selected()) {
      FormAction({ actionId: 'agent-account-delete', label: this.localized($r('app.string.settings_clear_local_configuration_178')), quiet: true, destructive: true,
        available: !this.busy, onAction: (): void => { this.deleting = !this.deleting; } })
      if (this.deleting) {
        Column({ space: ComponentMetrics.spaceSm }) {
          Text(this.localized($r('app.string.settings_remove_credentials_saved_on_your_phone_running_remote_tasks_are_u_179')))
            .fontSize(ComponentMetrics.typeCaption).lineHeight(ComponentMetrics.lineCaption).fontColor($r('app.color.text_secondary'))
          Flex({ direction: FlexDirection.Row, wrap: FlexWrap.Wrap,
            space: { main: LengthMetrics.vp(ComponentMetrics.spaceSm), cross: LengthMetrics.vp(ComponentMetrics.spaceSm) } }) {
            FormAction({ label: this.localized($r('app.string.settings_cancel_180')), actionId: 'agent-account-delete-cancel', available: !this.busy,
              onAction: (): void => { this.deleting = false; } })
            FormAction({ label: this.operation === 'remove' ? this.localized($r('app.string.settings_clearing_181')) : this.localized($r('app.string.settings_confirm_clear_182')), actionId: 'agent-account-delete-confirm', destructive: true,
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
      SettingsHeader({ title: this.page === 'catalog' ? this.localized($r('app.string.settings_add_model_service_183')) : this.page === 'chatgpt' ? 'OpenAI · ChatGPT' : this.page === 'codex' ? 'OpenAI Codex' : this.page === 'detail' ? agentProviderLabel(this.provider) : this.localized($r('app.string.settings_model_services_52')),
        provider: this.page === 'detail' ? this.provider : this.page === 'chatgpt' ? 'openai' : this.page === 'codex' ? 'openai-codex' : '',
        backLabel: this.page === 'list' ? this.localized($r('app.string.settings_settings_184')) : this.localized($r('app.string.settings_model_services_52')),
        backVisible: this.rootBackVisible || this.page !== 'list', actionEnabled: !this.editorStatus().busy,
        actionLabel: this.page === 'list' ? this.localized($r('app.string.settings_add_185')) : '', actionId: 'agent-provider-add', onBack: () => this.back(), onAction: () => this.openCatalog() })

      if ((this.page === 'codex' || this.page === 'chatgpt') && this.error) {
        Row({ space: 8 }) {
          Text(this.error).fontSize(12).fontColor($r('app.color.error_color')).layoutWeight(1)
          Button(this.localized($r('app.string.settings_retry_186')), { type: ButtonType.Normal }).height(44).backgroundColor(Color.Transparent).fontColor(this.accent)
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
