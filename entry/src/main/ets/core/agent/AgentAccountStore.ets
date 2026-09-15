import { CredentialInfo } from '../credentials/Credential';
import {
  AgentAccountInfo, AgentAccountInput, AgentAccountStorage, AgentAccountValidation,
  validAgentAccount, validAgentProvider, normalizeAgentAccountBaseUrl, normalizeAgentProviderConfig, agentCanKeepKey, copyAgentAccount, agentProviderLabel
} from './AgentAccount';
import { CredentialVault } from '../credentials/CredentialVault';

/** Serializes metadata and vault changes; replacing a key never overwrites the old credential in place. */
export class AgentAccountStore {
  private storage: AgentAccountStorage;
  private vault: CredentialVault;
  private newId: () => string;
  private clock: () => number;
  private serial: Promise<void> = Promise.resolve();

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

  async save(input: AgentAccountInput, apiKey: string): Promise<AgentAccountInfo> {
    if (!input || typeof input.id !== 'string' || !/^[a-zA-Z0-9-]{1,100}$/.test(input.id) ||
      !validAgentProvider(input.provider) ||
      typeof apiKey !== 'string' || apiKey.length > 16384 || /[\u0000-\u0020\u007f]/.test(apiKey)) {
      throw new Error('请检查供应商和 API Key');
    }
    const baseUrl = normalizeAgentAccountBaseUrl(input.provider, input.baseUrl);
    const config = normalizeAgentProviderConfig(input.provider, input.config);
    const snapshot: AgentAccountInput = { id: input.id, provider: input.provider,
      baseUrl, config };
    let result: AgentAccountInfo | undefined = undefined;
    try {
      await this.change(async (): Promise<void> => {
        const accounts = await this.records();
        const existing = accounts.find((account: AgentAccountInfo) => account.id === snapshot.id);
        if (existing && existing.provider !== snapshot.provider) throw new Error('供应商不能更换，请打开对应供应商配置');
        if (accounts.some((account: AgentAccountInfo) => account.provider === snapshot.provider && account.id !== snapshot.id)) {
          throw new Error('该供应商已配置，请重新打开后编辑');
        }
        if (!apiKey && !existing) throw new Error('请填写 API Key');
        if (!apiKey && existing && !agentCanKeepKey(snapshot, existing)) {
          throw new Error('更换服务地址、服务商或云配置时，请重新填写 API Key');
        }
        await this.vault.unlock();
        // Existing references must resolve before accepting an unchanged key.
        if (!apiKey && existing) {
          const key = await this.vault.read(existing.credentialId, 'apiKey', false);
          key.secret = ''; key.passphrase = '';
        }
        const credentialId = apiKey ? 'agent-key-' + this.newId() : existing!.credentialId;
        const changed = !existing || !!apiKey || !agentCanKeepKey(snapshot, existing);
        const now = Math.max(this.clock(), existing ? existing.updatedAt + 1 : 0);
        const next: AgentAccountInfo = { id: snapshot.id, provider: snapshot.provider,
          baseUrl, config, model: existing?.model, credentialId, validation: changed ? 'unverified' : existing!.validation,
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
          result = copyAgentAccount(next);
          // Metadata has committed. A cleanup failure must not report that the save failed.
          await this.cleanup(saved).catch(() => {});
        } catch (error) {
          if (staged) await this.vault.remove(credentialId).catch(() => {});
          throw new Error((error as Error).message);
        }
      });
    } finally { apiKey = ''; }
    if (!result) throw new Error('配置未能保存');
    return copyAgentAccount(result);
  }

  async remove(id: string): Promise<void> {
    return this.change(async (): Promise<void> => {
      const accounts = await this.records();
      if (!accounts.some((account: AgentAccountInfo) => account.id === id)) return;
      await this.vault.unlock();
      const next = accounts.filter((account: AgentAccountInfo) => account.id !== id);
      await this.storage.write(next);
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
    const value = management ? await this.vault.read(account.credentialId, 'apiKey', unlock) :
      await this.vault.readForConnection(account.credentialId, 'apiKey');
    const secret = value.secret; value.secret = ''; value.passphrase = '';
    return secret;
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
      await this.storage.write(accounts);
    });
  }
}
