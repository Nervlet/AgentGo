import { localized } from '../../shared/i18n/Localization';
import { CODEX_SERVICE_AVAILABLE, modelProviderAvailable, modelServiceUnavailable } from '../agent/AgentProviderPolicy';
import { CredentialInfo, CredentialSecret } from '../credentials/Credential';
import { CredentialVault } from '../credentials/CredentialVault';
import { AgentAccountStore } from '../agent/AgentAccountStore';
import {
  AgentAccountInfo, AgentAccountInput, AgentAccountValidation, AgentProvider, AgentProviderConfig,
  validAgentProvider, agentSupportsValidation, defaultAgentBaseUrl, defaultAgentProviderConfig,
  normalizeAgentAccountBaseUrl, normalizeAgentProviderConfig
} from '../agent/AgentAccount';
import { HostProfile } from '../ssh/HostProfile';
import { AppAppearance, AppTheme, AppAccent, validAppAppearance } from '../settings/AppAppearance';
import { TerminalPreferences, TerminalFontId, validTerminalPreferences } from '../settings/TerminalPreferences';
import { validAppZoom } from '../settings/AppZoom';

export interface ConfigurationKeyMaterial {
  privateKey: string; publicKey: string; algorithm: string; fingerprint: string; encrypted: boolean;
}
export interface ConfigurationKeys {
  generate: () => Promise<ConfigurationKeyMaterial>;
  inspect: (text: string, phrase: string) => Promise<ConfigurationKeyMaterial>;
}
export interface ConfigurationInteraction {
  kind: string; accountId?: string; credentialId?: string; provider?: string; name?: string;
  baseUrl?: string; config?: AgentProviderConfig;
}
export interface ConfigurationInteractionResult {
  status: string; page: string; message: string;
}
export interface ApplicationConfigurationContext {
  vault: CredentialVault;
  accounts: AgentAccountStore;
  hosts: () => HostProfile[];
  detachCredential: (id: string) => Promise<void>;
  newCredentialId: () => string;
  keys: ConfigurationKeys;
  appearance: () => AppAppearance;
  previewAppearance: (value: AppAppearance) => void;
  saveAppearance: (value: AppAppearance) => void;
  commitAppearancePreview: () => void;
  terminal: () => TerminalPreferences;
  previewTerminal: (value: TerminalPreferences) => void;
  saveTerminal: (value: TerminalPreferences) => void;
  zoom: () => number;
  saveZoom: (percent: number) => void;
  requestInteraction: (request: ConfigurationInteraction) => ConfigurationInteractionResult;
  verifyAccount: (account: AgentAccountInfo, hostId: string) => Promise<AgentAccountValidation>;
  logoutAccount: (id: string, expectedUpdatedAt?: number) => Promise<void>;
}
/** Public tool arguments intentionally contain references, never passwords, API keys or private keys. */
export interface ConfigurationArgs {
  kind?: string; credentialId?: string; name?: string; expectedName?: string;
  accountId?: string; provider?: string; baseUrl?: string; configJson?: string;
  hostId?: string; hostIds?: string[]; expectedUpdatedAt?: number;
  theme?: string; accent?: string; fontSize?: number;
  terminalFontSize?: number; terminalFontId?: string; zoomPercent?: number;
}
export interface ConfigurationSettings { appearance: AppAppearance; terminal: TerminalPreferences; zoomPercent: number; }
export class ConfigurationApplyError extends Error {
  constructor(message: string) { super(message); }
}

/** UI and CodeMode share validation and mutations; device/window effects enter at the composition root. */
export class ApplicationConfiguration {
  private static instance?: ApplicationConfiguration;
  private context: ApplicationConfigurationContext;
  private serial: Promise<void> = Promise.resolve();
  constructor(context: ApplicationConfigurationContext) { this.context = context; }
  static configure(context: ApplicationConfigurationContext): void { ApplicationConfiguration.instance = new ApplicationConfiguration(context); }
  static manager(): ApplicationConfiguration {
    if (!ApplicationConfiguration.instance) throw new Error(localized($r('app.string.application_application_settings_are_not_ready')));
    return ApplicationConfiguration.instance;
  }
  static dispose(): void { ApplicationConfiguration.instance = undefined; }
  private text(value: string | undefined, label: string, max: number = 100): string {
    if (typeof value !== 'string' || !value.trim() || value.length > max || /[\u0000]/.test(value)) throw new Error(localized($r('app.string.application_invalid_field'), label));
    return value.trim();
  }
  private change(action: () => Promise<void>): Promise<void> {
    this.serial = this.serial.catch(() => {}).then(action); return this.serial;
  }
  listCredentials(): Promise<CredentialInfo[]> { return this.context.vault.list(); }
  async credential(id: string): Promise<CredentialInfo> {
    const found = (await this.listCredentials()).find((item: CredentialInfo) => item.id === id);
    if (!found) throw new Error(localized($r('app.string.application_ssh_credential_was_deleted_select_another'))); return found;
  }
  renameCredential(id: string, name: string, expectedName?: string): Promise<void> {
    return this.change(async (): Promise<void> => {
      await this.credential(id); await this.context.vault.rename(id, this.text(name, localized($r('app.string.application_credential_name')), 80), expectedName);
    });
  }
  removeCredential(id: string, expectedName?: string): Promise<void> {
    return this.change(async (): Promise<void> => {
      await this.context.vault.unlock(); const info = await this.credential(id);
      if (expectedName !== undefined && info.name !== expectedName) throw new Error(localized($r('app.string.application_credential_changed_read_it_again_before_deleting')));
      // Commit reference removal first. A failed state save must leave the usable credential intact.
      await this.context.detachCredential(id); await this.context.vault.remove(id, expectedName);
    });
  }
  async saveCredential(mode: string, name: string, secret: string = '', phrase: string = '',
    active: () => boolean = (): boolean => true, deviceOnly: boolean = false): Promise<CredentialInfo | undefined> {
    if (!['generate', 'import', 'password'].includes(mode)) throw new Error(localized($r('app.string.application_invalid_credential_type')));
    name = this.text(name, localized($r('app.string.application_credential_name')), 80);
    if (mode !== 'generate' && !secret) throw new Error(localized($r('app.string.application_enter_credential_content')));
    try {
      await this.context.vault.unlock(); if (!active()) return undefined;
      const info: CredentialInfo = { id: this.context.newCredentialId(), name, kind: mode === 'password' ? 'password' : 'privateKey',
        algorithm: '', fingerprint: '', publicKey: '', encryptedKey: false, createdAt: Date.now() };
      if (deviceOnly) info.deviceOnly = true;
      if (mode !== 'password') {
        const key = mode === 'generate' ? await this.context.keys.generate() : await this.context.keys.inspect(secret, phrase);
        info.algorithm = key.algorithm; info.fingerprint = key.fingerprint; info.publicKey = key.publicKey; info.encryptedKey = key.encrypted;
        if (mode === 'generate') { secret = key.privateKey; phrase = ''; }
        key.privateKey = '';
      }
      if (!active()) return undefined;
      await this.context.vault.save(info, { kind: info.kind, secret, passphrase: phrase }); return info;
    } finally { secret = ''; phrase = ''; }
  }
  async updateCredential(info: CredentialInfo, name: string, replacement: string, phrase: string, updating: boolean): Promise<void> {
    if (!updating) { await this.renameCredential(info.id, name, info.name); return; }
    await this.credential(info.id); name = this.text(name, localized($r('app.string.application_credential_name')), 80);
    if (info.kind === 'password' && !replacement) throw new Error(localized($r('app.string.application_enter_a_new_password')));
    let value: CredentialSecret | undefined = undefined;
    try {
      if (info.kind === 'password') value = { kind: 'password', secret: replacement, passphrase: '' };
      else {
        value = await this.context.vault.read(info.id, info.kind, true); value.passphrase = phrase;
        const inspected = await this.context.keys.inspect(value.secret, phrase); inspected.privateKey = '';
      }
      await this.context.vault.save({ id: info.id, name, kind: info.kind, algorithm: info.algorithm, fingerprint: info.fingerprint,
        publicKey: info.publicKey, encryptedKey: info.encryptedKey, createdAt: info.createdAt }, value, info.name);
    } finally { if (value) { value.secret = ''; value.passphrase = ''; } replacement = ''; phrase = ''; }
  }
  listAccounts(): Promise<AgentAccountInfo[]> { return this.context.accounts.list(); }
  saveAccount(input: AgentAccountInput, key: string, savedCredentialId?: string, expectedUpdatedAt?: number): Promise<AgentAccountInfo> {
    return this.context.accounts.save(input, key, savedCredentialId, expectedUpdatedAt);
  }
  async removeAccount(id: string, expectedUpdatedAt?: number): Promise<void> {
    const account = (await this.listAccounts()).find((item: AgentAccountInfo) => item.id === id);
    if (account?.authType === 'oauth') await this.context.logoutAccount(id, expectedUpdatedAt);
    else await this.context.accounts.remove(id, expectedUpdatedAt);
  }
  async setAccountHosts(id: string, hostIds: string[], expectedUpdatedAt?: number): Promise<AgentAccountInfo> {
    const hosts = this.context.hosts();
    if (!Array.isArray(hostIds) || hostIds.some((id: string) => !hosts.some((host: HostProfile) =>
      host.id === id && !host.removed)))
      throw new Error(localized($r('app.string.application_authorized_host_does_not_exist_or_was_removed')));
    return this.context.accounts.setAllowedHosts(id, hostIds, expectedUpdatedAt);
  }
  async verifyAccount(id: string, hostId: string = '', verify?: (account: AgentAccountInfo) => Promise<AgentAccountValidation>): Promise<AgentAccountValidation> {
    const account = (await this.listAccounts()).find((item: AgentAccountInfo) => item.id === id);
    if (!account) throw new Error(localized($r('app.string.application_model_configuration_was_deleted_select_another')));
    if (!agentSupportsValidation(account.provider)) throw new Error(localized($r('app.string.application_this_provider_does_not_support_model_list_validation_yet')));
    const result = verify ? await verify(account) : await this.context.verifyAccount(account, hostId);
    if (result === 'unverified') throw new Error(localized($r('app.string.application_validation_is_incomplete_check_the_remote_connection_and_retry')));
    await this.context.accounts.setValidation(account.id, account.updatedAt, result);
    const latest = (await this.listAccounts()).find((item: AgentAccountInfo) => item.id === id);
    if (!latest || latest.updatedAt !== account.updatedAt) throw new Error(localized($r('app.string.application_model_configuration_changed_validate_again')));
    return result;
  }
  appearance(): AppAppearance { return this.context.appearance(); }
  setAppearance(value: AppAppearance, preview: boolean = false): void {
    if (!validAppAppearance(value)) throw new Error(localized($r('app.string.application_invalid_appearance_settings')));
    if (preview) this.context.previewAppearance(value); else this.context.saveAppearance(value);
  }
  commitAppearancePreview(): void { this.context.commitAppearancePreview(); }
  setTerminal(value: TerminalPreferences, preview: boolean = false): void {
    if (!validTerminalPreferences(value)) throw new Error(localized($r('app.string.application_invalid_terminal_appearance_settings')));
    if (preview) this.context.previewTerminal(value); else this.context.saveTerminal(value);
  }
  setZoom(percent: number): void { if (!validAppZoom(percent)) throw new Error(localized($r('app.string.application_interface_zoom_must_be_80_140_in_5_increments'))); this.context.saveZoom(percent); }
  settings(): ConfigurationSettings { return { appearance: this.appearance(), terminal: this.context.terminal(), zoomPercent: this.context.zoom() }; }
  updateSettings(args: ConfigurationArgs): ConfigurationSettings {
    const current = this.settings();
    const appearance: AppAppearance = { theme: (args.theme ?? current.appearance.theme) as AppTheme,
      accent: (args.accent ?? current.appearance.accent) as AppAccent, fontSize: args.fontSize ?? current.appearance.fontSize };
    const terminal: TerminalPreferences = { fontId: (args.terminalFontId ?? current.terminal.fontId) as TerminalFontId,
      fontSize: args.terminalFontSize ?? current.terminal.fontSize };
    // Validate the complete patch before applying any part, including window density changes.
    if (!validAppAppearance(appearance) || !validTerminalPreferences(terminal) ||
      args.zoomPercent !== undefined && !validAppZoom(args.zoomPercent)) throw new Error(localized($r('app.string.application_invalid_appearance_settings')));
    try {
      if (args.theme !== undefined || args.accent !== undefined || args.fontSize !== undefined) this.setAppearance(appearance);
      if (args.terminalFontSize !== undefined || args.terminalFontId !== undefined) this.setTerminal(terminal);
      if (args.zoomPercent !== undefined) this.setZoom(args.zoomPercent);
    } catch (error) { throw new ConfigurationApplyError((error as Error).message || localized($r('app.string.application_some_settings_could_not_be_saved'))); }
    return this.settings();
  }
  request(request: ConfigurationInteraction): ConfigurationInteractionResult {
    if (!['credentialImport', 'credentialPassword', 'credentialUnlock', 'modelAccount', 'modelLogin'].includes(request.kind))
      throw new Error(localized($r('app.string.application_invalid_configuration_interaction_type')));
    if (request.provider && !validAgentProvider(request.provider)) throw new Error(localized($r('app.string.application_invalid_model_provider')));
    if ((request.kind === 'modelLogin' && !CODEX_SERVICE_AVAILABLE) || (request.provider && !modelProviderAvailable(request.provider))) {
      throw modelServiceUnavailable();
    }
    return this.context.requestInteraction(request);
  }
  private config(args: ConfigurationArgs, existing?: AgentAccountInfo): AgentAccountInput {
    const provider = args.provider ?? existing?.provider;
    if (provider && validAgentProvider(provider) && !modelProviderAvailable(provider)) throw modelServiceUnavailable();
    if (!provider || !validAgentProvider(provider) || provider === 'openai-codex') throw new Error(localized($r('app.string.application_choose_an_api_key_provider_use_the_native_sign_in_flow_for_chatgp')));
    let config: AgentProviderConfig | undefined = existing?.config ?? defaultAgentProviderConfig(provider as AgentProvider);
    if (args.configJson !== undefined) {
      config = JSON.parse(args.configJson) as AgentProviderConfig;
      if (!config || Array.isArray(config) || typeof config !== 'object' || Object.keys(config).some((key: string) =>
        !['region', 'azureDeployment', 'azureApiVersion', 'cloudflareAccountId', 'cloudflareGatewayId'].includes(key)))
        throw new Error(localized($r('app.string.application_only_public_model_provider_configuration_fields_are_allowed')));
    }
    const baseUrl = normalizeAgentAccountBaseUrl(provider as AgentProvider,
      args.baseUrl ?? existing?.baseUrl ?? defaultAgentBaseUrl(provider as AgentProvider));
    return { id: args.accountId ?? 'provider-' + provider, provider: provider as AgentProvider, baseUrl,
      config: normalizeAgentProviderConfig(provider as AgentProvider, config) };
  }
  async execute(name: string, args: ConfigurationArgs): Promise<string> {
    if (name === 'get_settings') return JSON.stringify(this.settings());
    if (name === 'update_settings') {
      try { return JSON.stringify(this.updateSettings(args)); }
      catch (error) {
        if (error instanceof ConfigurationApplyError) return JSON.stringify({ saved: false, error: error.message, settings: this.settings() });
        throw error as Error;
      }
    }
    if (name === 'list_credentials') {
      return JSON.stringify((await this.listCredentials()).filter((info: CredentialInfo) => !args.kind || info.kind === args.kind));
    }
    if (name === 'list_model_accounts') return JSON.stringify(await this.listAccounts());
    if (name === 'request_configuration') {
      let input: AgentAccountInput | undefined;
      if (args.baseUrl !== undefined || args.configJson !== undefined) {
        const existing = args.accountId ? (await this.listAccounts()).find((item: AgentAccountInfo) => item.id === args.accountId) : undefined;
        input = this.config(args, existing);
      }
      return JSON.stringify(this.request({ kind: this.text(args.kind, localized($r('app.string.application_interaction_type'))),
        accountId: args.accountId, credentialId: args.credentialId, provider: input?.provider ?? args.provider, name: args.name,
        baseUrl: input?.baseUrl, config: input?.config }));
    }
    if (['rename_credential', 'remove_credential', 'generate_ssh_key'].includes(name)) {
      if (!this.context.vault.isUnlocked()) return JSON.stringify(this.request({ kind: 'credentialUnlock', credentialId: args.credentialId, name: args.name }));
      if (name === 'generate_ssh_key') return JSON.stringify(await this.saveCredential('generate', this.text(args.name, localized($r('app.string.application_credential_name')), 80)));
      const id = this.text(args.credentialId, localized($r('app.string.application_credential_id')));
      if (name === 'rename_credential') await this.renameCredential(id, this.text(args.name, localized($r('app.string.application_credential_name')), 80), args.expectedName);
      else await this.removeCredential(id, args.expectedName);
      return JSON.stringify({ saved: true, credentialId: id });
    }
    const id = this.text(args.accountId ?? (name === 'configure_model_account' && args.provider ? 'provider-' + args.provider : undefined), localized($r('app.string.application_model_configuration_id')));
    if (name === 'remove_model_account') { await this.removeAccount(id, args.expectedUpdatedAt); return JSON.stringify({ removed: true, accountId: id }); }
    if (name === 'set_model_account_hosts') return JSON.stringify(await this.setAccountHosts(id, args.hostIds!, args.expectedUpdatedAt));
    if (name === 'verify_model_account') return JSON.stringify({ accountId: id, validation: await this.verifyAccount(id, args.hostId ?? '') });
    if (name === 'configure_model_account') {
      const existing = (await this.listAccounts()).find((item: AgentAccountInfo) => item.id === id);
      const input = this.config({ kind: args.kind, credentialId: args.credentialId, accountId: id, provider: args.provider,
        baseUrl: args.baseUrl, configJson: args.configJson }, existing);
      if ((!existing && !args.credentialId) || !this.context.vault.isUnlocked()) return JSON.stringify(this.request({ kind: 'modelAccount',
        accountId: input.id, provider: input.provider, credentialId: args.credentialId, baseUrl: input.baseUrl, config: input.config }));
      return JSON.stringify(await this.saveAccount(input, '', args.credentialId, args.expectedUpdatedAt));
    }
    throw new Error(localized($r('app.string.application_application_configuration_capability_was_not_found')));
  }
}
