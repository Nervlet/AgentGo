import { localized } from '../../shared/i18n/Localization';
import { CredentialInfo } from '../credentials/Credential';
import {
  AgentAccountInfo, AgentAccountInput, AgentAccountStorage, AgentAccountValidation, AgentConnectionCredential,
  validAgentAccount, validAgentProvider, normalizeAgentAccountBaseUrl, normalizeAgentProviderConfig, agentCanKeepKey, copyAgentAccount, agentProviderLabel
} from './AgentAccount';
import { CredentialVault } from '../credentials/CredentialVault';
import { OAuthCredential, OAuthSecretStorage, copyOAuthCredential, clearOAuthCredential } from './oauth/OAuthCredential';
import { AgentSignInRequiredError } from './AgentErrorKind';
import { CODEX_SERVICE_AVAILABLE, modelProviderAvailable, modelServiceUnavailable, selectableAccounts } from './AgentProviderPolicy';

/** Serializes metadata and vault changes; replacing a key never overwrites the old credential in place. */
export class AgentAccountStore {
  private storage: AgentAccountStorage;
  private vault: CredentialVault;
  private newId: () => string;
  private clock: () => number;
  private serial: Promise<void> = Promise.resolve();
  private oauthStorage?: OAuthSecretStorage;
  private refreshOAuth?: (value: OAuthCredential) => Promise<OAuthCredential>;
  private refreshing: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private listeners: Set<() => void> = new Set<() => void>();
  subscribe(listener: () => void): () => void { this.listeners.add(listener); return (): void => { this.listeners.delete(listener); }; }
  /** Sync changes metadata only; secrets remain in the native credential vault and OAuth stays device-owned. */
  async applySynced(account: AgentAccountInfo | undefined, provider: string, expected: string): Promise<boolean> {
    let applied = false;
    await this.change(async (): Promise<void> => {
      const accounts = await this.records();
      const current = accounts.find((item: AgentAccountInfo) => item.provider === provider);
      if (current?.authType === 'oauth') return;
      const actual = current ? JSON.stringify({ provider: current.provider, baseUrl: current.baseUrl,
        config: current.config, credentialId: current.credentialId }) : '';
      if (actual !== expected) return;
      if (account && (!validAgentAccount(account) || account.provider !== provider || account.authType === 'oauth'))
        throw new Error('SYNC_INVALID');
      const next = accounts.filter((item: AgentAccountInfo) => item.provider !== provider);
      if (account) next.push(account);
      await this.storage.write(next); applied = true; this.publish();
    });
    return applied;
  }
  private publish(): void { this.listeners.forEach((listener: () => void): void => { try { listener(); } catch (_) {} }); }
  configureOAuth(storage: OAuthSecretStorage, refresh: (value: OAuthCredential) => Promise<OAuthCredential>): void {
    this.oauthStorage = storage; this.refreshOAuth = refresh;
  }
  private secrets(): OAuthSecretStorage { if (!this.oauthStorage) throw new Error(localized($r('app.string.agent_sign_in_storage_is_not_initialized_26'))); return this.oauthStorage; }

  constructor(storage: AgentAccountStorage, vault: CredentialVault, newId: () => string,
    clock: () => number = (): number => Date.now()) {
    this.storage = storage; this.vault = vault; this.newId = newId; this.clock = clock;
  }

  private async records(): Promise<AgentAccountInfo[]> {
    const accounts = await this.storage.read();
    const ids: Set<string> = new Set<string>();
    const providers: Set<string> = new Set<string>();
    if (!Array.isArray(accounts) || accounts.length > 100) throw new Error(localized($r('app.string.agent_model_configuration_is_damaged_the_original_file_is_preserved_27')));
    for (const account of accounts) {
      if (!validAgentAccount(account) || ids.has(account.id)) throw new Error(localized($r('app.string.agent_model_configuration_is_damaged_or_includes_unsupported_providers_the_28')));
      if (providers.has(account.provider)) throw new Error(localized($r('app.string.agent_duplicate_configurations_for_the_same_provider_the_original_file_29')));
      ids.add(account.id); providers.add(account.provider);
    }
    return accounts.map((account: AgentAccountInfo) => copyAgentAccount(account));
  }

  async list(): Promise<AgentAccountInfo[]> {
    await this.serial.catch(() => {});
    return selectableAccounts(await this.records());
  }

  private change(action: () => Promise<void>): Promise<void> {
    this.serial = this.serial.catch(() => {}).then(action);
    return this.serial;
  }

  private async cleanup(accounts: AgentAccountInfo[]): Promise<void> {
    if (!this.vault.isUnlocked()) return;
    const keys = await this.vault.list(['apiKey']);
    for (const key of keys) {
      if (key.id.startsWith('agent-key-') && !key.syncProtected && !accounts.some((account: AgentAccountInfo) => account.credentialId === key.id)) {
        await this.vault.remove(key.id);
      }
    }
  }

  /** Call after a successful unlock to retry cleanup left by an interrupted storage update. */
  cleanupOrphans(): Promise<void> {
    return this.change(async (): Promise<void> => { await this.cleanup(await this.records()); });
  }

  async save(input: AgentAccountInput, apiKey: string, savedCredentialId?: string, expectedUpdatedAt?: number): Promise<AgentAccountInfo> {
    if (!input || typeof input.id !== 'string' || !/^[a-zA-Z0-9-]{1,100}$/.test(input.id) ||
      !validAgentProvider(input.provider) || input.provider === 'openai-codex' ||
      typeof apiKey !== 'string' || apiKey.length > 16384 || /[\u0000-\u0020\u007f]/.test(apiKey)) {
      throw new Error(localized($r('app.string.agent_check_the_provider_and_api_key_30')));
    }
    if (!modelProviderAvailable(input.provider)) throw modelServiceUnavailable();
    const baseUrl = normalizeAgentAccountBaseUrl(input.provider, input.baseUrl);
    if (savedCredentialId !== undefined && (!/^[a-zA-Z0-9-]{1,100}$/.test(savedCredentialId) || apiKey))
      throw new Error(localized($r('app.string.agent_select_an_existing_api_key_credential_or_enter_a_31')));
    const config = normalizeAgentProviderConfig(input.provider, input.config);
    const snapshot: AgentAccountInput = { id: input.id, provider: input.provider,
      baseUrl, config };
    let result: AgentAccountInfo | undefined = undefined;
    try {
      await this.change(async (): Promise<void> => {
        const accounts = await this.records();
        const existing = accounts.find((account: AgentAccountInfo) => account.id === snapshot.id);
        if (expectedUpdatedAt !== undefined && (!existing || existing.updatedAt !== expectedUpdatedAt))
          throw new Error(localized($r('app.string.agent_model_configuration_changed_reload_before_saving_32')));
        if (existing && existing.provider !== snapshot.provider) throw new Error(localized($r('app.string.agent_the_provider_cannot_be_changed_open_the_corresponding_provider_33')));
        if (accounts.some((account: AgentAccountInfo) => account.provider === snapshot.provider && account.id !== snapshot.id)) {
          throw new Error(localized($r('app.string.agent_this_provider_is_already_configured_reopen_it_to_edit_34')));
        }
        if (!apiKey && !savedCredentialId && !existing) throw new Error(localized($r('app.string.agent_enter_an_api_key_35')));
        if (!apiKey && existing && !agentCanKeepKey(snapshot, existing) &&
          (!savedCredentialId || savedCredentialId === existing.credentialId)) {
          throw new Error(localized($r('app.string.agent_re_enter_the_api_key_when_changing_the_service_36')));
        }
        await this.vault.unlock();
        // Existing references must resolve before accepting an unchanged key.
        if (!apiKey && (savedCredentialId || existing)) {
          const key = await this.vault.read(savedCredentialId ?? existing!.credentialId, 'apiKey', false);
          key.secret = ''; key.passphrase = '';
        }
        const credentialId = apiKey ? 'agent-key-' + this.newId() : savedCredentialId ?? existing!.credentialId;
        const changed = !existing || !!apiKey || credentialId !== existing.credentialId || !agentCanKeepKey(snapshot, existing);
        const now = Math.max(this.clock(), existing ? existing.updatedAt + 1 : 0);
        const next: AgentAccountInfo = { id: snapshot.id, provider: snapshot.provider,
          baseUrl, config, credentialId, validation: changed ? 'unverified' : existing!.validation,
          validatedAt: changed ? 0 : existing!.validatedAt, createdAt: existing?.createdAt ?? now, updatedAt: now };
        let staged = false;
        try {
          if (apiKey) {
            const info: CredentialInfo = { id: credentialId, name: agentProviderLabel(next.provider) + ' API Key', kind: 'apiKey', algorithm: '',
              fingerprint: '', publicKey: '', encryptedKey: false, createdAt: now };
            await this.vault.save(info, { kind: 'apiKey', secret: apiKey, passphrase: '' });
            staged = true;
          }
          const saved = existing ? accounts.map((account: AgentAccountInfo) => account.id === next.id ? next : account) : accounts.concat([next]);
          await this.storage.write(saved.map((account: AgentAccountInfo) => copyAgentAccount(account)));
          result = copyAgentAccount(next); this.publish();
          // Metadata has committed. A cleanup failure must not report that the save failed.
          await this.cleanup(saved).catch(() => {});
          if (existing?.authType === 'oauth') await this.secrets().remove(existing.credentialId).catch(() => {});
        } catch (error) {
          if (staged) await this.vault.remove(credentialId).catch(() => {});
          throw new Error((error as Error).message);
        }
      });
    } finally { apiKey = ''; }
    if (!result) throw new Error(localized($r('app.string.agent_could_not_save_the_configuration_37')));
    return copyAgentAccount(result);
  }

  async remove(id: string, expectedUpdatedAt?: number): Promise<void> {
    return this.change(async (): Promise<void> => {
      const accounts = await this.records();
      const removed = accounts.find((account: AgentAccountInfo) => account.id === id);
      if (expectedUpdatedAt !== undefined && (!removed || removed.updatedAt !== expectedUpdatedAt))
        throw new Error(localized($r('app.string.agent_model_configuration_changed_reload_before_deleting_38')));
      if (!removed) return;
      if (removed.authType !== 'oauth') await this.vault.unlock();
      const next = accounts.filter((account: AgentAccountInfo) => account.id !== id);
      await this.storage.write(next); this.publish();
      if (removed.authType === 'oauth') await this.secrets().remove(removed.credentialId).catch(() => {});
      // Keys referenced by other accounts are preserved. An interrupted cleanup can be retried.
      await this.cleanup(next).catch(() => {});
    });
  }

  async readKey(id: string, unlock: boolean = true): Promise<string> {
    return this.readAccountKey(id, true, unlock);
  }

  async readKeyForConnection(id: string): Promise<string> {
    return this.readAccountKey(id, false, false);
  }

  private async readAccountKey(id: string, management: boolean, unlock: boolean): Promise<string> {
    await this.serial.catch(() => {});
    const account = (await this.records()).find((item: AgentAccountInfo) => item.id === id);
    if (!account) throw new Error(localized($r('app.string.agent_model_configuration_was_deleted_select_it_again_39')));
    if (!modelProviderAvailable(account.provider)) throw modelServiceUnavailable();
    if (account.authType === 'oauth') throw new Error(localized($r('app.string.agent_this_account_uses_sign_in_authorization_read_it_through_40')));
    const value = management ? await this.vault.read(account.credentialId, 'apiKey', unlock) :
      await this.vault.readForConnection(account.credentialId, 'apiKey');
    const secret = value.secret; value.secret = ''; value.passphrase = '';
    return secret;
  }

  /** A login is staged under a new immutable secret id, then the public reference commits atomically. */
  async saveOAuth(value: OAuthCredential, active: () => boolean = (): boolean => true): Promise<AgentAccountInfo> {
    if (!CODEX_SERVICE_AVAILABLE) throw modelServiceUnavailable();
    const token = copyOAuthCredential(value); const provider = 'openai-codex'; let result: AgentAccountInfo | undefined = undefined;
    try {
      await this.change(async (): Promise<void> => {
        if (!active()) throw new Error(localized($r('app.string.agent_sign_in_canceled_41')));
        const accounts = await this.records(); const existing = accounts.find((item: AgentAccountInfo): boolean => item.provider === provider);
        const now = Math.max(this.clock(), existing ? existing.updatedAt + 1 : 0);
        const credentialId = 'agent-oauth-' + this.newId();
        const next: AgentAccountInfo = { id: existing?.id ?? 'account-' + this.newId(), provider,
          baseUrl: 'https://chatgpt.com/backend-api', authType: 'oauth',
          oauth: { accountId: token.accountId, expiresAt: token.expiresAt, allowedHostIds: [] },
          credentialId, validation: 'verified', validatedAt: now, createdAt: existing?.createdAt ?? now, updatedAt: now };
        if (!validAgentAccount(next)) throw new Error(localized($r('app.string.agent_invalid_signed_in_account_configuration_42')));
        await this.secrets().write(credentialId, token);
        try {
          if (!active()) throw new Error(localized($r('app.string.agent_sign_in_canceled_41')));
          const saved = existing ? accounts.map((item: AgentAccountInfo): AgentAccountInfo => item.id === next.id ? next : item) : accounts.concat([next]);
          await this.storage.write(saved);
          // Cancellation may arrive while the atomic file write is in flight. Restore before releasing the queue.
          if (!active()) { await this.storage.write(accounts); throw new Error(localized($r('app.string.agent_sign_in_canceled_41'))); }
          result = copyAgentAccount(next); this.publish();
        } catch (error) {
          // Never remove the new secret if restoration failed and metadata still references it.
          const current = await this.records();
          if (!current.some((item: AgentAccountInfo): boolean => item.credentialId === credentialId)) await this.secrets().remove(credentialId).catch(() => {});
          throw error as Error;
        }
        if (existing?.authType === 'oauth') await this.secrets().remove(existing.credentialId).catch(() => {});
      });
    } finally { clearOAuthCredential(token); }
    if (!result) throw new Error(localized($r('app.string.agent_sign_in_incomplete_43'))); return copyAgentAccount(result);
  }

  async setAllowedHosts(id: string, hostIds: string[], expectedUpdatedAt?: number): Promise<AgentAccountInfo> {
    if (!CODEX_SERVICE_AVAILABLE) throw modelServiceUnavailable();
    if (!Array.isArray(hostIds) || hostIds.length > 100 || hostIds.some((host: string): boolean =>
      typeof host !== 'string' || !/^[a-zA-Z0-9-]{1,100}$/.test(host) || host === 'local')) throw new Error(localized($r('app.string.agent_invalid_authorized_machine_44')));
    const hosts = Array.from(new Set<string>(hostIds)); let result: AgentAccountInfo | undefined = undefined;
    await this.change(async (): Promise<void> => {
      const accounts = await this.records(); const account = accounts.find((item: AgentAccountInfo): boolean => item.id === id);
      if (!account || account.authType !== 'oauth' || !account.oauth) throw new Error(localized($r('app.string.agent_the_signed_in_account_was_deleted_select_it_again_45')));
      if (expectedUpdatedAt !== undefined && account.updatedAt !== expectedUpdatedAt)
        throw new Error(localized($r('app.string.agent_model_configuration_changed_reload_before_saving_authorization_46')));
      const guard = this.vault.connectionGuard(); guard();
      account.oauth.allowedHostIds = hosts.slice(); account.updatedAt = Math.max(this.clock(), account.updatedAt + 1);
      await this.storage.write(accounts); result = copyAgentAccount(account); this.publish();
    });
    if (!result) throw new Error(localized($r('app.string.agent_could_not_save_authorization_scope_47'))); return copyAgentAccount(result);
  }

  private authorized(account: AgentAccountInfo, hostId?: string): void {
    if (!modelProviderAvailable(account.provider)) throw modelServiceUnavailable();
    if (hostId !== undefined && (!hostId || account.authType === 'oauth' && !account.oauth?.allowedHostIds.includes(hostId)))
      throw new Error(localized($r('app.string.agent_this_machine_is_not_authorized_for_chatgpt_select_allowed_48')));
  }

  /** Read access only; refresh tokens remain in native account storage. */
  async credentialForConnection(id: string, hostId?: string): Promise<AgentConnectionCredential> {
    const guard = this.vault.connectionGuard(); guard();
    await this.serial.catch(() => {});
    let account = (await this.records()).find((item: AgentAccountInfo): boolean => item.id === id);
    if (!account) throw new Error(localized($r('app.string.agent_model_configuration_was_deleted_select_it_again_39'))); this.authorized(account, hostId);
    if (account.authType !== 'oauth') return { apiKey: await this.readKeyForConnection(id) };
    if (!account.oauth || account.oauth.expiresAt <= this.clock() + 60000) {
      let pending = this.refreshing.get(id);
      if (!pending) {
        pending = this.performRefresh(id); this.refreshing.set(id, pending);
        const captured = pending;
        pending.then((): void => { if (this.refreshing.get(id) === captured) this.refreshing.delete(id); },
          (): void => { if (this.refreshing.get(id) === captured) this.refreshing.delete(id); });
      }
      await pending;
    }
    guard(); await this.serial.catch(() => {});
    account = (await this.records()).find((item: AgentAccountInfo): boolean => item.id === id);
    if (!account || account.authType !== 'oauth')
      throw new AgentSignInRequiredError(localized($r('app.string.agent_this_account_was_signed_out_sign_in_again_49')));
    this.authorized(account, hostId);
    const reference = account.credentialId; const secret = await this.secrets().read(reference);
    try {
      guard(); await this.serial.catch(() => {});
      const latest = (await this.records()).find((item: AgentAccountInfo): boolean => item.id === id);
      guard();
      if (!latest || latest.credentialId !== reference) throw new Error(localized($r('app.string.agent_sign_in_state_changed_try_again_50'))); this.authorized(latest, hostId);
      if (secret.expiresAt <= this.clock()) throw new AgentSignInRequiredError(localized($r('app.string.agent_chatgpt_sign_in_expired_sign_in_again_51')));
      return { apiKey: secret.access, authType: 'oauth', accountId: secret.accountId, expiresAt: secret.expiresAt };
    } finally { clearOAuthCredential(secret); }
  }

  private async performRefresh(id: string): Promise<void> {
    await this.serial.catch(() => {});
    const account = (await this.records()).find((item: AgentAccountInfo): boolean => item.id === id);
    if (!account || account.authType !== 'oauth')
      throw new AgentSignInRequiredError(localized($r('app.string.agent_this_account_was_signed_out_sign_in_again_49')));
    const old = await this.secrets().read(account.credentialId); let next: OAuthCredential | undefined = undefined;
    try {
      if (!this.refreshOAuth) throw new Error(localized($r('app.string.agent_sign_in_service_is_not_initialized_25')));
      next = copyOAuthCredential(await this.refreshOAuth(old));
      if (next.accountId !== old.accountId)
        throw new AgentSignInRequiredError(localized($r('app.string.agent_the_signed_in_account_changed_sign_in_again_52')));
      const refreshed = next;
      await this.change(async (): Promise<void> => {
        const accounts = await this.records(); const current = accounts.find((item: AgentAccountInfo): boolean => item.id === id);
        // Logout/relogin invalidates this immutable reference. Scope-only changes remain preserved.
        if (!current || current.authType !== 'oauth' || current.credentialId !== account.credentialId || !current.oauth)
          throw new AgentSignInRequiredError(localized($r('app.string.agent_sign_in_state_changed_sign_in_again_53')));
        const credentialId = 'agent-oauth-' + this.newId();
        await this.secrets().write(credentialId, refreshed);
        const oldId = current.credentialId;
        current.credentialId = credentialId; current.oauth.expiresAt = refreshed.expiresAt;
        // Token rotation is not a user configuration change and must not invalidate an active session.
        try { await this.storage.write(accounts); }
        catch (_) { await this.secrets().remove(credentialId).catch(() => {}); throw new Error(localized($r('app.string.agent_could_not_save_refreshed_authorization_try_again_54'))); }
        this.publish(); await this.secrets().remove(oldId).catch(() => {});
      });
    } finally { clearOAuthCredential(old); if (next) clearOAuthCredential(next); }
  }

  async setValidation(id: string, checkedUpdatedAt: number, validation: AgentAccountValidation): Promise<void> {
    if (validation !== 'verified' && validation !== 'failed' && validation !== 'unverified') throw new Error(localized($r('app.string.agent_invalid_configuration_verification_state_55')));
    return this.change(async (): Promise<void> => {
      const accounts = await this.records();
      const account = accounts.find((item: AgentAccountInfo) => item.id === id);
      // A reply from an earlier configuration must never validate its replacement.
      if (!account || account.updatedAt !== checkedUpdatedAt) return;
      account.validation = validation;
      account.validatedAt = validation === 'unverified' ? 0 : this.clock();
      await this.storage.write(accounts); this.publish();
    });
  }
}
