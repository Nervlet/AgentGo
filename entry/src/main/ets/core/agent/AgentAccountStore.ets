import { CredentialInfo } from '../credentials/Credential';
import {
  AgentAccountInfo, AgentAccountInput, AgentAccountStorage, AgentAccountValidation, AgentConnectionCredential,
  validAgentAccount, validAgentProvider, normalizeAgentAccountBaseUrl, normalizeAgentProviderConfig, agentCanKeepKey, copyAgentAccount, agentProviderLabel
} from './AgentAccount';
import { CredentialVault } from '../credentials/CredentialVault';
import { OAuthCredential, OAuthSecretStorage, copyOAuthCredential, clearOAuthCredential } from './oauth/OAuthCredential';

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
  private publish(): void { this.listeners.forEach((listener: () => void): void => { try { listener(); } catch (_) {} }); }
  configureOAuth(storage: OAuthSecretStorage, refresh: (value: OAuthCredential) => Promise<OAuthCredential>): void {
    this.oauthStorage = storage; this.refreshOAuth = refresh;
  }
  private secrets(): OAuthSecretStorage { if (!this.oauthStorage) throw new Error('登录存储未初始化'); return this.oauthStorage; }

  constructor(storage: AgentAccountStorage, vault: CredentialVault, newId: () => string,
    clock: () => number = (): number => Date.now()) {
    this.storage = storage; this.vault = vault; this.newId = newId; this.clock = clock;
  }

  private async records(): Promise<AgentAccountInfo[]> {
    const accounts = await this.storage.read();
    const ids: Set<string> = new Set<string>();
    const providers: Set<string> = new Set<string>();
    if (!Array.isArray(accounts) || accounts.length > 100) throw new Error('模型配置数据损坏，原文件已保留');
    for (const account of accounts) {
      if (!validAgentAccount(account) || ids.has(account.id)) throw new Error('模型配置数据损坏或含不支持的供应商，原文件已保留');
      if (providers.has(account.provider)) throw new Error('同一供应商存在重复配置，原文件已保留');
      ids.add(account.id); providers.add(account.provider);
    }
    return accounts.map((account: AgentAccountInfo) => copyAgentAccount(account));
  }

  async list(): Promise<AgentAccountInfo[]> {
    await this.serial.catch(() => {});
    return this.records();
  }

  private change(action: () => Promise<void>): Promise<void> {
    this.serial = this.serial.catch(() => {}).then(action);
    return this.serial;
  }

  private async cleanup(accounts: AgentAccountInfo[]): Promise<void> {
    if (!this.vault.isUnlocked()) return;
    const keys = await this.vault.list(['apiKey']);
    for (const key of keys) {
      if (key.id.startsWith('agent-key-') && !accounts.some((account: AgentAccountInfo) => account.credentialId === key.id)) {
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
      throw new Error('请检查供应商和 API Key');
    }
    const baseUrl = normalizeAgentAccountBaseUrl(input.provider, input.baseUrl);
    if (savedCredentialId !== undefined && (!/^[a-zA-Z0-9-]{1,100}$/.test(savedCredentialId) || apiKey))
      throw new Error('请选择已有 API Key 凭据，或填写新的 API Key');
    const config = normalizeAgentProviderConfig(input.provider, input.config);
    const snapshot: AgentAccountInput = { id: input.id, provider: input.provider,
      baseUrl, config };
    let result: AgentAccountInfo | undefined = undefined;
    try {
      await this.change(async (): Promise<void> => {
        const accounts = await this.records();
        const existing = accounts.find((account: AgentAccountInfo) => account.id === snapshot.id);
        if (expectedUpdatedAt !== undefined && (!existing || existing.updatedAt !== expectedUpdatedAt))
          throw new Error('模型配置已变化，请重新读取后保存');
        if (existing && existing.provider !== snapshot.provider) throw new Error('供应商不能更换，请打开对应供应商配置');
        if (accounts.some((account: AgentAccountInfo) => account.provider === snapshot.provider && account.id !== snapshot.id)) {
          throw new Error('该供应商已配置，请重新打开后编辑');
        }
        if (!apiKey && !savedCredentialId && !existing) throw new Error('请填写 API Key');
        if (!apiKey && existing && !agentCanKeepKey(snapshot, existing) &&
          (!savedCredentialId || savedCredentialId === existing.credentialId)) {
          throw new Error('更换服务地址、服务商或云配置时，请重新填写 API Key');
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
    if (!result) throw new Error('配置未能保存');
    return copyAgentAccount(result);
  }

  async remove(id: string, expectedUpdatedAt?: number): Promise<void> {
    return this.change(async (): Promise<void> => {
      const accounts = await this.records();
      const removed = accounts.find((account: AgentAccountInfo) => account.id === id);
      if (expectedUpdatedAt !== undefined && (!removed || removed.updatedAt !== expectedUpdatedAt))
        throw new Error('模型配置已变化，请重新读取后删除');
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
    if (!account) throw new Error('模型配置已删除，请重新选择');
    if (account.authType === 'oauth') throw new Error('此账号使用登录授权，请通过连接凭据接口读取');
    const value = management ? await this.vault.read(account.credentialId, 'apiKey', unlock) :
      await this.vault.readForConnection(account.credentialId, 'apiKey');
    const secret = value.secret; value.secret = ''; value.passphrase = '';
    return secret;
  }

  /** A login is staged under a new immutable secret id, then the public reference commits atomically. */
  async saveOAuth(value: OAuthCredential, active: () => boolean = (): boolean => true): Promise<AgentAccountInfo> {
    const token = copyOAuthCredential(value); const provider = token.chatgpt ? 'openai' : 'openai-codex'; let result: AgentAccountInfo | undefined = undefined;
    try {
      await this.change(async (): Promise<void> => {
        if (!active()) throw new Error('登录已取消');
        const accounts = await this.records(); const existing = accounts.find((item: AgentAccountInfo): boolean => item.provider === provider);
        const now = Math.max(this.clock(), existing ? existing.updatedAt + 1 : 0);
        const credentialId = 'agent-oauth-' + this.newId();
        const next: AgentAccountInfo = { id: existing?.id ?? 'account-' + this.newId(), provider,
          baseUrl: provider === 'openai' ? 'https://api.openai.com/v1' : 'https://chatgpt.com/backend-api', authType: 'oauth',
          oauth: { accountId: token.accountId, expiresAt: token.expiresAt, allowedHostIds: [], models: token.chatgpt?.modelIds.slice() },
          credentialId, validation: 'verified', validatedAt: now, createdAt: existing?.createdAt ?? now, updatedAt: now };
        if (!validAgentAccount(next)) throw new Error('登录账号配置无效');
        await this.secrets().write(credentialId, token);
        try {
          if (!active()) throw new Error('登录已取消');
          const saved = existing ? accounts.map((item: AgentAccountInfo): AgentAccountInfo => item.id === next.id ? next : item) : accounts.concat([next]);
          await this.storage.write(saved);
          // Cancellation may arrive while the atomic file write is in flight. Restore before releasing the queue.
          if (!active()) { await this.storage.write(accounts); throw new Error('登录已取消'); }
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
    if (!result) throw new Error('登录未完成'); return copyAgentAccount(result);
  }

  async chatGptRegistration(): Promise<OAuthCredential | undefined> {
    const guard = this.vault.connectionGuard(); await this.serial.catch(() => {}); guard();
    const account = (await this.records()).find((item: AgentAccountInfo) => item.provider === 'openai' && item.authType === 'oauth');
    if (!account) return undefined;
    const secret = await this.secrets().read(account.credentialId);
    try { guard(); return copyOAuthCredential(secret); } finally { clearOAuthCredential(secret); }
  }

  async setAllowedHosts(id: string, hostIds: string[], expectedUpdatedAt?: number): Promise<AgentAccountInfo> {
    if (!Array.isArray(hostIds) || hostIds.length > 100 || hostIds.some((host: string): boolean =>
      typeof host !== 'string' || !/^[a-zA-Z0-9-]{1,100}$/.test(host) || host === 'local')) throw new Error('授权机器无效');
    const hosts = Array.from(new Set<string>(hostIds)); let result: AgentAccountInfo | undefined = undefined;
    await this.change(async (): Promise<void> => {
      const accounts = await this.records(); const account = accounts.find((item: AgentAccountInfo): boolean => item.id === id);
      if (!account || account.authType !== 'oauth' || !account.oauth) throw new Error('登录账号已删除，请重新选择');
      if (expectedUpdatedAt !== undefined && account.updatedAt !== expectedUpdatedAt)
        throw new Error('模型配置已变化，请重新读取后保存授权');
      const guard = this.vault.connectionGuard(); guard();
      account.oauth.allowedHostIds = hosts.slice(); account.updatedAt = Math.max(this.clock(), account.updatedAt + 1);
      await this.storage.write(accounts); result = copyAgentAccount(account); this.publish();
    });
    if (!result) throw new Error('授权范围保存失败'); return copyAgentAccount(result);
  }

  private authorized(account: AgentAccountInfo, hostId?: string): void {
    if (hostId !== undefined && (!hostId || account.authType === 'oauth' && !account.oauth?.allowedHostIds.includes(hostId)))
      throw new Error('此机器尚未获得 ChatGPT 授权，请在模型服务中选择允许使用的机器');
  }

  /** Read access only; refresh tokens remain in native account storage. */
  async credentialForConnection(id: string, hostId?: string): Promise<AgentConnectionCredential> {
    const guard = this.vault.connectionGuard(); guard();
    await this.serial.catch(() => {});
    let account = (await this.records()).find((item: AgentAccountInfo): boolean => item.id === id);
    if (!account) throw new Error('模型配置已删除，请重新选择'); this.authorized(account, hostId);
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
    if (!account || account.authType !== 'oauth') throw new Error('登录账号已退出，请重新登录'); this.authorized(account, hostId);
    const reference = account.credentialId; const secret = await this.secrets().read(reference);
    try {
      guard(); await this.serial.catch(() => {});
      const latest = (await this.records()).find((item: AgentAccountInfo): boolean => item.id === id);
      guard();
      if (!latest || latest.credentialId !== reference) throw new Error('登录状态已变化，请重试'); this.authorized(latest, hostId);
      if (secret.expiresAt <= this.clock()) throw new Error('ChatGPT 登录已过期，请重新登录');
      return { apiKey: secret.access, authType: 'oauth', accountId: secret.accountId, expiresAt: secret.expiresAt };
    } finally { clearOAuthCredential(secret); }
  }

  private async performRefresh(id: string): Promise<void> {
    await this.serial.catch(() => {});
    const account = (await this.records()).find((item: AgentAccountInfo): boolean => item.id === id);
    if (!account || account.authType !== 'oauth') throw new Error('登录账号已退出，请重新登录');
    const old = await this.secrets().read(account.credentialId); let next: OAuthCredential | undefined = undefined;
    try {
      if (!this.refreshOAuth) throw new Error('登录服务未初始化');
      next = copyOAuthCredential(await this.refreshOAuth(old));
      if (next.accountId !== old.accountId) throw new Error('登录账号发生变化，请重新登录');
      const refreshed = next;
      await this.change(async (): Promise<void> => {
        const accounts = await this.records(); const current = accounts.find((item: AgentAccountInfo): boolean => item.id === id);
        // Logout/relogin invalidates this immutable reference. Scope-only changes remain preserved.
        if (!current || current.authType !== 'oauth' || current.credentialId !== account.credentialId || !current.oauth)
          throw new Error('登录状态已变化，请重新登录');
        const credentialId = 'agent-oauth-' + this.newId();
        await this.secrets().write(credentialId, refreshed);
        const oldId = current.credentialId;
        current.credentialId = credentialId; current.oauth.expiresAt = refreshed.expiresAt; current.oauth.models = refreshed.chatgpt?.modelIds.slice();
        // Token rotation is not a user configuration change and must not invalidate an active session.
        try { await this.storage.write(accounts); }
        catch (_) { await this.secrets().remove(credentialId).catch(() => {}); throw new Error('登录刷新保存失败，请重试'); }
        this.publish(); await this.secrets().remove(oldId).catch(() => {});
      });
    } finally { clearOAuthCredential(old); if (next) clearOAuthCredential(next); }
  }

  async setValidation(id: string, checkedUpdatedAt: number, validation: AgentAccountValidation): Promise<void> {
    if (validation !== 'verified' && validation !== 'failed' && validation !== 'unverified') throw new Error('配置验证状态无效');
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
