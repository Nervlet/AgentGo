import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { util, url } from '@kit.ArkTS';
import { HuksCredentialCipher } from '../credentials/HuksCredentialCipher';
import { DeviceCredentialStorage } from '../credentials/DeviceCredentialStorage';
import { CredentialRecord } from '../credentials/Credential';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';

export interface McpServerInfo { id: string; name: string; url: string; enabled: boolean; hasToken: boolean; revision: string; }
export interface McpServerSecret { id: string; name: string; url: string; enabled: boolean; token: string; revision: string; }
export interface McpServerDraft { id?: string; name: string; url: string; enabled: boolean; token?: string; clearToken?: boolean; revision?: string; }
export function validateMcpUrl(value: string): string {
  const text = value.trim();
  try {
    const parsed = new url.URL(text);
    if (text.length > 2048 || !['https:', 'http:'].includes(parsed.protocol) || !parsed.hostname || parsed.username || parsed.password || parsed.search || parsed.hash || /[\u0000-\u0020\\]/.test(text))
      throw new Error('invalid');
    return parsed.toString();
  } catch (_) { throw new Error(localized($r('app.string.settings_core_enter_a_complete_mcp_http_url_without_a_username_token_query_61'))); }

}
export function publicMcpServer(value: McpServerSecret): McpServerInfo {
  return { id: value.id, name: value.name, url: value.url, enabled: value.enabled, hasToken: !!value.token, revision: value.revision };
}
/** The UI and Agent share this service. Tokens never enter model context or WebView. */
export class McpService {
  private static current?: McpService;
  private path: string;
  private cipher: HuksCredentialCipher;
  private queue: Promise<void> = Promise.resolve();
  private listeners: Set<() => void> = new Set<() => void>();
  private constructor(context: common.UIAbilityContext) {
    this.path = context.filesDir + '/mcp-servers.sealed.json';
    this.cipher = new HuksCredentialCipher(new DeviceCredentialStorage(context));
  }
  static configure(context: common.UIAbilityContext): void { if (!McpService.current) McpService.current = new McpService(context); }
  static manager(): McpService { if (!McpService.current) throw new Error(localized($r('app.string.settings_core_mcp_service_is_not_ready_44'))); return McpService.current; }
  subscribe(listener: () => void): () => void { this.listeners.add(listener); return (): void => { this.listeners.delete(listener); }; }
  private async read(): Promise<McpServerSecret[]> {
    const raw = readSettingsFile(this.path, 1024000); if (!raw) return [];
    const record = JSON.parse(raw) as CredentialRecord;
    if (record.info?.id !== 'mcp-servers') throw new Error(localized($r('app.string.settings_core_cannot_read_mcp_configuration_62')));
    const result = JSON.parse(await this.cipher.open(record)) as McpServerSecret[];
    if (!Array.isArray(result) || result.length > 16) throw new Error(localized($r('app.string.settings_core_invalid_mcp_configuration_63')));
    result.forEach((server: McpServerSecret) => {
      if (!/^mcp-[a-f0-9-]{8,40}$/.test(server.id) || !server.name || typeof server.token !== 'string' || typeof server.enabled !== 'boolean' || !server.revision) throw new Error(localized($r('app.string.settings_core_invalid_mcp_configuration_63')));
      validateMcpUrl(server.url);
    });
    return result;
  }
  async list(): Promise<McpServerInfo[]> { await this.queue.catch(() => {}); return (await this.read()).map(publicMcpServer); }
  /** Native settings preview only; public list and Agent results remain redacted. */
  async savedToken(id: string, revision: string): Promise<string> {
    await this.queue.catch(() => {});
    const server = (await this.read()).find((item: McpServerSecret): boolean => item.id === id);
    if (!server || server.revision !== revision) throw new Error(localized($r('app.string.settings_core_configuration_changed_reopen_it_64')));
    return server.token;
  }
  async connection(id: string): Promise<McpServerSecret> {
    await this.queue.catch(() => {});
    const server = (await this.read()).find((item: McpServerSecret) => item.id === id && item.enabled);
    if (!server) throw new Error(localized($r('app.string.settings_core_mcp_service_disabled_or_removed_65'))); return server;
  }
  private change(operation: (servers: McpServerSecret[]) => McpServerSecret[]): Promise<McpServerInfo[]> {
    const running = this.queue.catch(() => {}).then(async (): Promise<McpServerInfo[]> => {
      const servers = operation(await this.read());
      const sealed = await this.cipher.seal('mcp-servers', JSON.stringify(servers));
      const record: CredentialRecord = { info: { id: 'mcp-servers', name: 'MCP', kind: 'pluginToken', algorithm: '', publicKey: '', fingerprint: '', encryptedKey: false, createdAt: Date.now() }, nonce: sealed.nonce, ciphertext: sealed.ciphertext };
      writeSettingsFile(this.path, JSON.stringify(record));
      this.listeners.forEach((listener: () => void) => { try { listener(); } catch (_) {} });
      return servers.map(publicMcpServer);
    });
    this.queue = running.then((): void => {}, (): void => {}); return running;
  }
  save(draft: McpServerDraft): Promise<McpServerInfo> {
    const name = draft.name.trim(); const url = validateMcpUrl(draft.url);
    if (!name || name.length > 60 || /[\r\n\u0000]/.test(name)) throw new Error(localized($r('app.string.settings_core_name_must_contain_1_60_characters_66')));
    if (draft.token !== undefined && (draft.token.length > 16000 || /[\r\n\u0000]/.test(draft.token))) throw new Error(localized($r('app.string.settings_core_invalid_access_token_format_67')));
    const id = draft.id ?? 'mcp-' + util.generateRandomUUID();
    return this.change((servers: McpServerSecret[]): McpServerSecret[] => {
      const existing = draft.id ? servers.find((item: McpServerSecret) => item.id === draft.id) : undefined;
      if (draft.id && (!existing || existing.revision !== draft.revision)) throw new Error(localized($r('app.string.settings_core_configuration_changed_reopen_before_editing_68')));
      if (existing?.token && existing.url !== url && !draft.token && !draft.clearToken) throw new Error(localized($r('app.string.settings_core_enter_or_clear_the_access_token_when_changing_the_url_69')));
      if (!existing && servers.length >= 16) throw new Error(localized($r('app.string.settings_core_save_up_to_16_mcp_services_70')));
      const server: McpServerSecret = { id, name, url, enabled: draft.enabled,
        token: draft.clearToken ? '' : draft.token?.trim() || existing?.token || '', revision: util.generateRandomUUID() };
      return existing ? servers.map((item: McpServerSecret) => item.id === existing.id ? server : item) : servers.concat([server]);
    }).then((servers: McpServerInfo[]): McpServerInfo => servers.find((server: McpServerInfo): boolean => server.id === id)!);
  }
  remove(id: string, revision: string): Promise<void> {
    return this.change((servers: McpServerSecret[]): McpServerSecret[] => {
      const found = servers.find((server: McpServerSecret) => server.id === id);
      if (!found || found.revision !== revision) throw new Error(localized($r('app.string.settings_core_configuration_changed_reopen_it_64')));
      return servers.filter((server: McpServerSecret) => server.id !== id);
    }).then((): void => {});
  }
}
