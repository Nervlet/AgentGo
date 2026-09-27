import { CloudflareConfig, CloudflarePublicConfig, CloudflarePatch, CloudflareStore, cloudflareTarget,
  validateCloudflare, publicCloudflare, patchCloudflare } from './CloudflareModels';

export type CloudflareListener = (target: string, value: CloudflarePublicConfig) => void;
/** Per-host atomic edits. Public reads never reveal either part of a service token. */
export class CloudflareService {
  private store: CloudflareStore;
  private queues: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private listeners: Set<CloudflareListener> = new Set<CloudflareListener>();
  private targets: Set<string> = new Set<string>();
  constructor(store: CloudflareStore) { this.store = store; }
  setTargets(ids: string[]): void { this.targets = new Set<string>(ids); }
  private target(id: string): string {
    cloudflareTarget(id);
    if (!this.targets.has(id)) throw new Error('SSH 连接已移除或尚未保存');
    return id;
  }
  subscribe(listener: CloudflareListener): () => void {
    this.listeners.add(listener); return (): void => { this.listeners.delete(listener); };
  }
  async get(target: string): Promise<CloudflarePublicConfig> {
    const config = await this.read(target);
    try { return publicCloudflare(config); }
    finally { config.clientId = ''; config.clientSecret = ''; }
  }
  private async read(target: string): Promise<CloudflareConfig> {
    this.target(target); await this.queues.get(target)?.catch(() => {}); this.target(target);
    return validateCloudflare(await this.store.load(target));
  }
  /** Internal transport boundary only; callers must drop credentials after opening WSS. */
  async connection(target: string): Promise<CloudflareConfig> {
    // Unsaved connection-test drafts have a fresh ID and no plugin configuration.
    cloudflareTarget(target); await this.queues.get(target)?.catch(() => {});
    return validateCloudflare(await this.store.load(target));
  }
  async configure(target: string, patch: CloudflarePatch, revision: number, guard?: () => void): Promise<CloudflarePublicConfig> {
    this.target(target);
    const captured: CloudflarePatch = { enabled: patch.enabled, hostname: patch.hostname, clientId: patch.clientId,
      clientSecret: patch.clientSecret, clearToken: patch.clearToken };
    let result: CloudflarePublicConfig | undefined;
    const pending = (this.queues.get(target) ?? Promise.resolve()).catch(() => {}).then(async (): Promise<void> => {
      this.target(target); guard?.();
      const previous = validateCloudflare(await this.store.load(target));
      let next: CloudflareConfig | undefined;
      try {
        this.target(target); guard?.();
        if (!Number.isSafeInteger(revision) || revision !== previous.revision) throw new Error('配置已被其他操作修改，请重新读取后合并');
        next = patchCloudflare(previous, captured);
        await this.store.save(target, next, (): void => { this.target(target); guard?.(); });
        result = publicCloudflare(next);
        this.listeners.forEach((listener: CloudflareListener) => {
          try { listener(target, publicCloudflare(next!)); } catch (_) { /* A view cannot roll back a durable save. */ }
        });
      } finally { previous.clientId = ''; previous.clientSecret = ''; if (next) { next.clientId = ''; next.clientSecret = ''; } }
    });
    this.queues.set(target, pending);
    try { await pending; return result!; }
    finally { captured.clientId = ''; captured.clientSecret = ''; if (this.queues.get(target) === pending) this.queues.delete(target); }
  }
}
