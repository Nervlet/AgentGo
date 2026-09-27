export class CloudflareConfig {
  enabled: boolean = false;
  hostname: string = '';
  clientId: string = '';
  clientSecret: string = '';
  revision: number = 0;
}
export interface CloudflarePublicConfig {
  enabled: boolean;
  hostname: string;
  hasServiceToken: boolean;
  revision: number;
}
export interface CloudflarePatch {
  enabled?: boolean;
  hostname?: string;
  clientId?: string;
  clientSecret?: string;
  clearToken?: boolean;
}
export function cloudflareTarget(id: string): string {
  if (typeof id !== 'string' || !/^[a-zA-Z0-9_-]{1,100}$/.test(id) || id === 'local') throw new Error('请选择已保存的 SSH 连接');
  return id;
}
export function cloudflareHostname(value: string): string {
  const hostname = value.trim().toLowerCase();
  if (hostname.length > 253 || hostname.indexOf('.') < 1 || !hostname.split('.').every((label: string): boolean =>
    /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(label)) || /^\d+(\.\d+){3}$/.test(hostname))
    throw new Error('请输入 Tunnel 的完整域名，不含协议、端口或路径');
  return hostname;
}
export function validateCloudflare(value: CloudflareConfig): CloudflareConfig {
  if (!value || typeof value.enabled !== 'boolean' || typeof value.hostname !== 'string' ||
    typeof value.clientId !== 'string' || typeof value.clientSecret !== 'string' ||
    !Number.isSafeInteger(value.revision) || value.revision < 0) throw new Error('Cloudflare 配置损坏，原文件已保留');
  const hostname = value.hostname ? cloudflareHostname(value.hostname) : '';
  if ((value.clientId && !/^[\x21-\x7e]{1,512}$/.test(value.clientId)) ||
    (value.clientSecret && !/^[\x21-\x7e]{1,4096}$/.test(value.clientSecret)) ||
    !!value.clientId !== !!value.clientSecret) throw new Error('Service Token 的 Client ID 和 Secret 必须成对填写，不能包含空白');
  if (value.enabled && (!hostname || !value.clientId)) throw new Error('启用前请保存 Tunnel 域名和 Access Service Token');
  return { enabled: value.enabled, hostname, clientId: value.clientId, clientSecret: value.clientSecret, revision: value.revision };
}
export function publicCloudflare(value: CloudflareConfig): CloudflarePublicConfig {
  return { enabled: value.enabled, hostname: value.hostname, hasServiceToken: !!value.clientId && !!value.clientSecret, revision: value.revision };
}
export function patchCloudflare(previous: CloudflareConfig, patch: CloudflarePatch): CloudflareConfig {
  const next: CloudflareConfig = { enabled: patch.enabled ?? previous.enabled, hostname: patch.hostname ?? previous.hostname,
    clientId: previous.clientId, clientSecret: previous.clientSecret, revision: previous.revision + 1 };
  if (next.hostname) next.hostname = cloudflareHostname(next.hostname);
  if (patch.clearToken) { next.clientId = ''; next.clientSecret = ''; }
  if (patch.clientId !== undefined || patch.clientSecret !== undefined) {
    next.clientId = patch.clientId ?? ''; next.clientSecret = patch.clientSecret ?? '';
  }
  // Never forward a saved credential to a newly entered origin without explicit replacement.
  if (previous.clientId && next.hostname !== previous.hostname && !patch.clearToken &&
    (patch.clientId === undefined || patch.clientSecret === undefined)) throw new Error('更换域名时请重新填写该域名的 Service Token');
  return validateCloudflare(next);
}
export interface CloudflareStore {
  load(target: string): Promise<CloudflareConfig>;
  save(target: string, config: CloudflareConfig, beforeCommit?: () => void): Promise<void>;
}
