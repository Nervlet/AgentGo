import { localized } from '../../shared/i18n/Localization';
import { url } from '@kit.ArkTS';

export type SubscriptionDownloadMode = 'direct' | 'current';
export type NetworkProxyMode = 'rule' | 'global';
export const MAX_NETWORK_PROXY_SUBSCRIPTION_BYTES: number = 512 * 1024;
export const MAX_NETWORK_PROXY_URL_LENGTH: number = 4096;
export const MAX_NETWORK_PROXY_NODE_LENGTH: number = 160;

export class NetworkProxyConfig {
  enabled: boolean = false;
  subscriptionUrl: string = '';
  subscriptionContent: string = '';
  mode: NetworkProxyMode = 'rule';
  selectedNode: string = '';
  /** App-owned optimistic concurrency version, persisted inside the encrypted payload. */
  revision?: number;
}

/** Omitted subscription fields preserve the existing encrypted secret. */
export class NetworkProxyPatch {
  reuseLocalSubscription?: boolean;
  enabled?: boolean;
  subscriptionUrl?: string;
  subscriptionContent?: string;
  mode?: NetworkProxyMode;
  selectedNode?: string;
}

export class PublicNetworkProxyConfig {
  enabled: boolean = false;
  mode: NetworkProxyMode = 'rule';
  selectedNode: string = '';
  hasSubscriptionUrl: boolean = false;
  hasSubscriptionContent: boolean = false;
}

export class NetworkProxyNode {
  name: string = '';
  type: string = '';
  delay: number = -1;
}

export class NetworkProxyStatus {
  enabled?: boolean;
  mode?: NetworkProxyMode;
  proxyRevision?: number;
  hasSubscriptionUrl?: boolean;
  hasSubscriptionContent?: boolean;
  state: string = 'disabled';
  message: string = '';
  node: string = '';
  version: string = '';
  updatedAt: number = 0;
  nodes: NetworkProxyNode[] = [];
}

export class NetworkProxySnapshot {
  targetId: string = 'local';
  revision: number = 0;
  config: PublicNetworkProxyConfig = new PublicNetworkProxyConfig();
  status: NetworkProxyStatus = new NetworkProxyStatus();
}

export class NetworkProxyOperationError extends Error {
  code: string;
  constructor(code: string, message: string) { super(message); this.code = code; }
}

export function publicNetworkProxyConfig(config: NetworkProxyConfig): PublicNetworkProxyConfig {
  return { enabled: config.enabled, mode: config.mode, selectedNode: config.selectedNode,
    hasSubscriptionUrl: config.subscriptionUrl.length > 0, hasSubscriptionContent: config.subscriptionContent.length > 0 };
}

export function copyNetworkProxyStatus(status: NetworkProxyStatus): NetworkProxyStatus {
  return { state: status.state, message: status.message, node: status.node, version: status.version,
    enabled: status.enabled, mode: status.mode, proxyRevision: status.proxyRevision,
    hasSubscriptionUrl: status.hasSubscriptionUrl, hasSubscriptionContent: status.hasSubscriptionContent,
    updatedAt: status.updatedAt, nodes: status.nodes.map((node: NetworkProxyNode): NetworkProxyNode =>
      ({ name: node.name, type: node.type, delay: node.delay })) };
}

export function copyNetworkProxyConfig(value: NetworkProxyConfig): NetworkProxyConfig {
  return { enabled: value.enabled, subscriptionUrl: value.subscriptionUrl,
    subscriptionContent: value.subscriptionContent, mode: value.mode, selectedNode: value.selectedNode, revision: value.revision };
}

export function mergeNetworkProxyPatch(previous: NetworkProxyConfig, patch: NetworkProxyPatch,
  local?: NetworkProxyConfig, requireSubscription: boolean = true): NetworkProxyConfig {
  if (!patch || Array.isArray(patch) || typeof patch !== 'object') throw new NetworkProxyOperationError('INVALID_ARGUMENT', localized($r('app.string.settings_core_invalid_network_acceleration_configuration_change_71')));
  const fields = ['enabled', 'mode', 'selectedNode', 'subscriptionUrl', 'subscriptionContent', 'reuseLocalSubscription'];
  if (Object.keys(patch).some((key: string): boolean => !fields.includes(key)))
    throw new NetworkProxyOperationError('INVALID_ARGUMENT', localized($r('app.string.settings_core_network_acceleration_configuration_contains_unsupported_fiel_72')));
  if (patch.reuseLocalSubscription !== undefined && typeof patch.reuseLocalSubscription !== 'boolean')
    throw new NetworkProxyOperationError('INVALID_ARGUMENT', localized($r('app.string.settings_core_invalid_subscription_reuse_parameters_73')));
  const next = copyNetworkProxyConfig(previous);
  if (patch.reuseLocalSubscription) {
    if (patch.subscriptionUrl !== undefined || patch.subscriptionContent !== undefined)
      throw new NetworkProxyOperationError('INVALID_ARGUMENT', localized($r('app.string.settings_core_do_not_enter_another_subscription_when_reusing_the_on_device_74')));
    if (!local?.subscriptionUrl) throw new NetworkProxyOperationError('LOCAL_SUBSCRIPTION_MISSING', localized($r('app.string.settings_core_no_subscription_link_saved_on_this_device_configure_one_firs_75')));
    next.subscriptionUrl = local.subscriptionUrl;
    next.subscriptionContent = local.subscriptionContent;
    next.selectedNode = local.selectedNode;
  }
  if (patch.enabled !== undefined) next.enabled = patch.enabled;
  if (patch.mode !== undefined) next.mode = patch.mode;
  if (patch.selectedNode !== undefined) next.selectedNode = patch.selectedNode;
  if (patch.subscriptionUrl !== undefined) {
    next.subscriptionUrl = patch.subscriptionUrl;
    if (patch.subscriptionContent === undefined && patch.subscriptionUrl !== previous.subscriptionUrl) next.subscriptionContent = '';
  }
  if (patch.subscriptionContent !== undefined) {
    next.subscriptionContent = patch.subscriptionContent;
    if (patch.subscriptionUrl === undefined && patch.subscriptionContent.length > 0) next.subscriptionUrl = '';
  }
  return validateNetworkProxyConfig(next, requireSubscription);
}

export function validateNetworkProxyTarget(targetId: string): string {
  if (typeof targetId !== 'string' || !/^[a-zA-Z0-9_-]{1,100}$/.test(targetId)) throw new Error(localized($r('app.string.settings_core_invalid_device_for_network_acceleration_configuration_76')));
  return targetId;
}

/** Count wire bytes without keeping another unencrypted copy of a subscription. */
function utf8Size(value: string): number {
  let bytes = 0;
  for (let index = 0; index < value.length; index++) {
    const code = value.charCodeAt(index);
    if (code <= 0x7f) bytes += 1;
    else if (code <= 0x7ff) bytes += 2;
    else if (code >= 0xd800 && code <= 0xdbff) {
      const low = value.charCodeAt(index + 1);
      if (!(low >= 0xdc00 && low <= 0xdfff)) throw new Error(localized($r('app.string.settings_core_network_acceleration_configuration_contains_invalid_unicode__77')));
      bytes += 4; index += 1;
    } else {
      if (code >= 0xdc00 && code <= 0xdfff) throw new Error(localized($r('app.string.settings_core_network_acceleration_configuration_contains_invalid_unicode__77')));
      bytes += 3;
    }
  }
  return bytes;
}

export function validateSubscriptionUrl(value: string): void {
  if (!value) return;
  try {
    if (!/^https:\/\//i.test(value) || /[\s\\\u0000-\u001f\u007f]/.test(value)) throw new Error('invalid');
    const address = url.URL.parseURL(value);
    // Do not allow userinfo, including an otherwise empty userinfo prefix.
    const authority = value.slice(value.indexOf('://') + 3).split(/[/?#]/)[0];
    if (address.protocol !== 'https:' || !address.hostname || address.username || address.password ||
      address.hash || value.includes('#') || !authority || authority.includes('@') ||
      (address.port && (!/^\d+$/.test(address.port) || Number(address.port) < 1 || Number(address.port) > 65535))) throw new Error('invalid');
  } catch (_) { throw new Error(localized($r('app.string.settings_core_subscription_url_must_be_a_valid_https_url_without_login_cre_78'))); }
}

export function validateNetworkProxyConfig(value: NetworkProxyConfig, requireSubscription: boolean = true): NetworkProxyConfig {
  if (!value || Array.isArray(value) || typeof value.enabled !== 'boolean' || !['rule', 'global'].includes(value.mode) ||
    typeof value.subscriptionUrl !== 'string' || typeof value.subscriptionContent !== 'string' ||
    typeof value.selectedNode !== 'string' || value.subscriptionUrl.length > MAX_NETWORK_PROXY_URL_LENGTH ||
    value.subscriptionContent.length > MAX_NETWORK_PROXY_SUBSCRIPTION_BYTES || value.selectedNode.length > MAX_NETWORK_PROXY_NODE_LENGTH ||
    /[\u0000-\u0008\u000a-\u001f\u007f]/.test(value.selectedNode) ||
    /[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/.test(value.subscriptionContent) ||
    (value.revision !== undefined && (!Number.isSafeInteger(value.revision) || value.revision < 0))) throw new Error(localized($r('app.string.settings_core_invalid_network_acceleration_configuration_format_79')));
  const result = copyNetworkProxyConfig(value);
  result.subscriptionUrl = result.subscriptionUrl.trim();
  result.subscriptionContent = result.subscriptionContent.trim();
  utf8Size(result.subscriptionUrl); utf8Size(result.selectedNode);
  if (utf8Size(value.subscriptionContent) > MAX_NETWORK_PROXY_SUBSCRIPTION_BYTES) throw new Error(localized($r('app.string.settings_core_subscription_content_exceeds_512_kib_80')));
  validateSubscriptionUrl(result.subscriptionUrl);
  if (requireSubscription && result.enabled && !result.subscriptionUrl && !result.subscriptionContent) throw new Error(localized($r('app.string.settings_core_enter_a_subscription_url_or_import_configuration_text_81')));
  return result;
}
