import { parseDocument } from 'yaml';

export const ID = 'network-proxy';
export const MAX_SUBSCRIPTION_BYTES = 512 * 1024;
export class NetworkProxyError extends Error {
  constructor(code, message) { super(message); this.code = code; }
}
export function reject(code, message) { throw new NetworkProxyError(code, message); }
export function normalizeConfig(input, previous = {}) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) reject('INVALID_ARGUMENT', '代理配置无效');
  const enabled=input.enabled??previous.enabled??false;
  if (typeof enabled !== 'boolean') reject('INVALID_ARGUMENT', '请选择是否启用代理');
  const mode = input.mode ?? previous.mode ?? 'rule';
  if (!['rule', 'global'].includes(mode)) reject('INVALID_ARGUMENT', '代理模式无效');
  const result = { ...previous, enabled, mode };
  for (const key of ['subscriptionUrl', 'subscriptionContent', 'selectedNode']) {
    if (input[key] !== undefined) {
      if (typeof input[key] !== 'string' || input[key].includes('\0')) reject('INVALID_ARGUMENT', '代理配置字段无效');
      result[key] = key === 'selectedNode' ? input[key] : input[key].trim();
    }
  }
  if (result.subscriptionUrl) {
    let url; try { url = new URL(result.subscriptionUrl); } catch { reject('INVALID_ARGUMENT', '订阅地址无效'); }
    if (url.protocol !== 'https:' || url.username || url.password || url.hash || result.subscriptionUrl.length > 4096) reject('INVALID_ARGUMENT', '订阅请使用 HTTPS 地址');
  }
  if (result.subscriptionContent && Buffer.byteLength(result.subscriptionContent) > MAX_SUBSCRIPTION_BYTES) reject('SUBSCRIPTION_TOO_LARGE', '订阅内容超过 512 KiB');
  if (result.selectedNode && (result.selectedNode.length > 160 || /[\u0000-\u0008\u000a-\u001f\u007f]/.test(result.selectedNode))) reject('INVALID_ARGUMENT', '线路名称无效');
  return result;
}

// Accept node subscriptions, never execute a downloaded full Clash configuration.
// Raw URI subscriptions are normalized locally before reaching this validator.
const forbiddenNodeFields = new Set(['interface-name','routing-mark','dialer-proxy','plugin','plugin-opts','private-key-file','certificate','private-key','ca','ca-str','ca-file','cert-file','key-file','client-cert','client-key']);
function validateNodeFields(value, root, ancestors = new Set(), depth = 0) {
  if (!value || typeof value !== 'object') return;
  if (depth > 32 || ancestors.has(value)) reject('INVALID_SUBSCRIPTION', '订阅线路嵌套过深或包含循环引用');
  ancestors.add(value);
  for (const [key, child] of Object.entries(value)) {
    // Mihomo's structure decoder treats underscores as hyphens and folds case.
    const normalized = key.toLowerCase().replaceAll('_', '-');
    if (forbiddenNodeFields.has(normalized)) {
      // WireGuard's root private-key is inline key material, not a TLS file.
      // Require canonical 32-byte Base64 so a path can never reach the parser.
      const inlineWireGuardKey = value === root && root.type === 'wireguard' && normalized === 'private-key' &&
        typeof child === 'string' && /^[A-Za-z0-9+/]{43}=$/.test(child) &&
        Buffer.from(child, 'base64').length === 32 && Buffer.from(child, 'base64').toString('base64') === child;
      if (!inlineWireGuardKey) reject('INVALID_SUBSCRIPTION', '订阅线路含有不支持的本地插件或文件配置');
    }
    validateNodeFields(child, root, ancestors, depth + 1);
  }
  ancestors.delete(value);
}
export function subscriptionNodes(content) {
  if (!content || Buffer.byteLength(content) > MAX_SUBSCRIPTION_BYTES) reject('INVALID_SUBSCRIPTION', '请填写配置内容，大小不超过 512 KiB');
  let value;
  try {
    const document = parseDocument(content, { uniqueKeys: true, maxAliasCount: 20 });
    if (document.errors.length) throw Error('yaml');
    value = document.toJS({ maxAliasCount: 20 });
  } catch { reject('INVALID_SUBSCRIPTION', '配置内容无法解析，请检查后重试'); }
  if (!Array.isArray(value?.proxies) || !value.proxies.length || value.proxies.length > 1000) reject('INVALID_SUBSCRIPTION', '配置需要包含 1 至 1000 条可用线路');
  const names = new Set();
  return value.proxies.map(proxy => {
    if (proxy && typeof proxy === 'object' && !Array.isArray(proxy) && typeof proxy.port === 'string' && /^[0-9]+$/.test(proxy.port)) proxy.port = Number(proxy.port);
    if (!proxy || typeof proxy !== 'object' || Array.isArray(proxy) || typeof proxy.name !== 'string' || !proxy.name || proxy.name.length > 160 || /[\u0000-\u0008\u000a-\u001f\u007f]/.test(proxy.name) || ['DIRECT','REJECT','GLOBAL','AgentGo'].includes(proxy.name) || names.has(proxy.name)) reject('INVALID_SUBSCRIPTION', '订阅存在无效、重复或保留的线路名称');
    if (typeof proxy.type !== 'string' || !['ss','ssr','vmess','vless','trojan','hysteria','hysteria2','tuic','socks5','http','wireguard','snell','anytls','mieru'].includes(proxy.type)) reject('INVALID_SUBSCRIPTION', '订阅包含暂不支持的线路类型');
    if (typeof proxy.server !== 'string' || !proxy.server || proxy.server.length > 253 || /[\s/\\\u0000]/.test(proxy.server) || !Number.isInteger(proxy.port) || proxy.port < 1 || proxy.port > 65535) reject('INVALID_SUBSCRIPTION', '订阅线路服务器或端口无效');
    // Do not permit imported nodes to select another local adapter, proxy chain,
    // executable plugin or file-backed credential outside this private directory.
    validateNodeFields(proxy, proxy);
    names.add(proxy.name);
    return JSON.parse(JSON.stringify(proxy));
  });
}

const privateRules = ['IP-CIDR,127.0.0.0/8,DIRECT,no-resolve','IP-CIDR,10.0.0.0/8,DIRECT,no-resolve','IP-CIDR,172.16.0.0/12,DIRECT,no-resolve','IP-CIDR,192.168.0.0/16,DIRECT,no-resolve','IP-CIDR,169.254.0.0/16,DIRECT,no-resolve','IP-CIDR6,::1/128,DIRECT,no-resolve','IP-CIDR6,fc00::/7,DIRECT,no-resolve','IP-CIDR6,fe80::/10,DIRECT,no-resolve','DOMAIN,localhost,DIRECT','DOMAIN-SUFFIX,local,DIRECT'];
const domesticDomains = ['cn','aliyuncs.com','aliyun.com','volces.com','volcengine.com','deepseek.com','moonshot.ai','moonshot.cn','bigmodel.cn','minimaxi.com','minimax.io','baidu.com','bcebos.com','tencent.com','myqcloud.com','qq.com','huaweicloud.com','huawei.com','gitee.com','npmmirror.com'];
export function coreConfig(config, nodes, connection) {
  const selected = config.selectedNode || nodes[0].name;
  if (!nodes.some(node => node.name === selected)) reject('NODE_NOT_FOUND', '所选线路不在当前订阅中');
  const ordered = [selected, ...nodes.map(node => node.name).filter(name => name !== selected)];
  return {
    'mixed-port': connection.port, 'allow-lan': false, 'bind-address': '127.0.0.1',
    authentication: [`${connection.username}:${connection.password}`],
    'skip-auth-prefixes': [], 'external-controller': `127.0.0.1:${connection.controllerPort}`, secret: connection.secret,
    mode: 'rule', 'log-level': 'silent', ipv6: true,
    tun: { enable: false }, dns: { enable: false },
    profile: { 'store-selected': false, 'store-fake-ip': false },
    proxies: nodes, 'proxy-groups': [{ name: 'AgentGo', type: 'select', proxies: ordered }],
    rules: [...privateRules, ...(config.mode === 'rule' ? domesticDomains.map(domain => `DOMAIN-SUFFIX,${domain},DIRECT`) : []), 'MATCH,AgentGo']
  };
}
