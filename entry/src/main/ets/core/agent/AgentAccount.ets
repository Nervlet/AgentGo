import { localized } from '../../shared/i18n/Localization';
import { agentProviderProfiles, AgentProviderModel, AgentProviderConfigKey } from './AgentProviderCatalog';
import { AgentModelConfig, AgentCredential } from './AgentProtocol';

export type AgentProvider = "deepseek" | "moonshotai-cn" | "kimi-coding" | "minimax-cn" | "zai-coding-cn" | "qwen-token-plan-cn" | "xiaomi" | "xiaomi-token-plan-cn" | "ant-ling" | "amazon-bedrock" | "anthropic" | "azure" | "baseten" | "cerebras" | "cloudflare-ai-gateway" | "cloudflare-workers-ai" | "fireworks" | "github-copilot" | "google" | "google-vertex" | "groq" | "huggingface" | "minimax" | "mistral" | "moonshotai" | "nvidia" | "openai" | "openai-codex" | "opencode-go" | "opencode" | "openrouter" | "qwen-token-plan" | "qwen-token-plan-individual" | "radius" | "together" | "vercel-ai-gateway" | "xai" | "xiaomi-token-plan-ams" | "xiaomi-token-plan-sgp" | "zai";
export const DEFAULT_AGENT_PROVIDER: AgentProvider = 'deepseek';
export type AgentAccountValidation = 'unverified' | 'verified' | 'failed';

/** Public configuration only. API keys belong exclusively to CredentialVault. */
export type AgentProviderConfig = AgentModelConfig;
export interface AgentOAuthInfo { accountId: string; expiresAt: number; allowedHostIds: string[]; models?: string[]; }
export interface AgentConnectionCredential extends AgentCredential {}
export interface AgentAccountInfo {
  authType?: 'apiKey' | 'oauth';
  oauth?: AgentOAuthInfo;
  id: string;
  provider: AgentProvider;
  baseUrl: string;
  config?: AgentProviderConfig;
  credentialId: string;
  validation: AgentAccountValidation;
  validatedAt: number;
  createdAt: number;
  updatedAt: number;
}

export interface AgentAccountInput {
  id: string;
  provider: AgentProvider;
  baseUrl: string;
  config?: AgentProviderConfig;
}

export interface AgentAccountStorage {
  read(): Promise<AgentAccountInfo[]>;
  write(accounts: AgentAccountInfo[]): Promise<void>;
}

export function agentProviderLabel(provider: AgentProvider): string {
  return agentProviderProfiles().find((item) => item.id === provider)?.label ?? localized($r('app.string.agent_unknown_provider_0'));
}

export function defaultAgentBaseUrl(provider: AgentProvider): string {
  return agentProviderProfiles().find((item) => item.id === provider)?.baseUrl ?? '';
}

export function defaultAgentModel(provider: AgentProvider): string {
  return agentProviderProfiles().find((item) => item.id === provider)?.defaultModel ?? '';
}

export function agentProviderModels(provider: AgentProvider): AgentProviderModel[] {
  return agentProviderProfiles().find((item) => item.id === provider)?.models ?? [];
}

export function agentAccountModels(account: AgentAccountInfo): AgentProviderModel[] {
  const models = agentProviderModels(account.provider);
  return account.provider === 'openai' && account.authType === 'oauth' ?
    (account.oauth?.models ?? []).map((id: string) => models.find((model: AgentProviderModel) => model.id === id)).filter((model: AgentProviderModel | undefined): boolean => model !== undefined) as AgentProviderModel[] : models;
}

export function agentProviderHint(provider: AgentProvider): string {
  return agentProviderProfiles().find((item) => item.id === provider)?.keyHint ?? localized($r('app.string.agent_select_a_valid_model_provider_1'));
}

export function agentSupportsValidation(provider: AgentProvider): boolean {
  return agentProviderProfiles().find((item) => item.id === provider)?.validationSupported ?? false;
}

export function agentValidationLabel(account: AgentAccountInfo): string {
  if (!validAgentProvider(account.provider)) return localized($r('app.string.agent_invalid_provider_2'));
  if (account.authType === 'oauth') return account.oauth && account.oauth.expiresAt > Date.now() ? localized($r('app.string.agent_signed_in_auto_renewal_3')) : localized($r('app.string.agent_signed_in_refresh_pending_4'));
  if (account.validation === 'verified') return localized($r('app.string.agent_model_list_verified_5'));
  if (account.validation === 'failed') return localized($r('app.string.agent_verification_failed_6'));
  return localized($r('app.string.agent_saved_not_verified_7'));
}

export function validAgentProvider(provider: string): boolean {
  return agentProviderProfiles().some((item) => item.id === provider);
}

/** Reject credentials in URLs. Plain HTTP is reserved for loopback services on the SSH host. */
export function normalizeAgentBaseUrl(value: string): string {
  const normalized = value.trim().replace(/\/+$/, '');
  const match = /^(https?):\/\/(\[[a-fA-F0-9:]+\]|[a-zA-Z0-9.-]+)(?::([0-9]{1,5}))?(\/[^\s?#]*)?$/.exec(normalized);
  if (!match || normalized.length > 2048 || /[\\\u0000-\u0020\u007f]/.test(normalized)) {
    throw new Error(localized($r('app.string.agent_enter_a_complete_service_url_without_credentials_api_keys_8')));
  }
  const host = match[2].toLowerCase();
  if (match[3] && (Number(match[3]) < 1 || Number(match[3]) > 65535)) throw new Error(localized($r('app.string.agent_invalid_service_port_9')));
  if (match[1] !== 'https' && host !== 'localhost' && host !== '127.0.0.1' && host !== '[::1]') {
    throw new Error(localized($r('app.string.agent_use_https_for_model_services_http_is_only_supported_10')));
  }
  return normalized;
}

export function agentConfigValue(config: AgentProviderConfig | undefined, key: AgentProviderConfigKey): string {
  if (key === 'region') return config?.region ?? '';
  if (key === 'azureDeployment') return config?.azureDeployment ?? '';
  if (key === 'azureApiVersion') return config?.azureApiVersion ?? '';
  if (key === 'cloudflareAccountId') return config?.cloudflareAccountId ?? '';
  return config?.cloudflareGatewayId ?? '';
}
export function copyAgentProviderConfig(config: AgentProviderConfig | undefined): AgentProviderConfig {
  return { region: config?.region, azureDeployment: config?.azureDeployment, azureApiVersion: config?.azureApiVersion,
    cloudflareAccountId: config?.cloudflareAccountId, cloudflareGatewayId: config?.cloudflareGatewayId };
}
export function withAgentConfigValue(config: AgentProviderConfig | undefined, key: AgentProviderConfigKey, value: string): AgentProviderConfig {
  const next = copyAgentProviderConfig(config);
  if (key === 'region') next.region = value;
  else if (key === 'azureDeployment') next.azureDeployment = value;
  else if (key === 'azureApiVersion') next.azureApiVersion = value;
  else if (key === 'cloudflareAccountId') next.cloudflareAccountId = value;
  else next.cloudflareGatewayId = value;
  return next;
}
export function defaultAgentProviderConfig(provider: AgentProvider): AgentProviderConfig {
  let config: AgentProviderConfig = {};
  const profile = agentProviderProfiles().find((item) => item.id === provider);
  for (const field of profile?.configFields ?? []) if (field.defaultValue) config = withAgentConfigValue(config, field.key, field.defaultValue);
  return config;
}
export function normalizeAgentProviderConfig(provider: AgentProvider, config: AgentProviderConfig | undefined): AgentProviderConfig | undefined {
  const profile = agentProviderProfiles().find((item) => item.id === provider);
  if (!profile) throw new Error(localized($r('app.string.agent_select_a_valid_model_provider_1')));
  if (config !== undefined && (!config || typeof config !== 'object' || Array.isArray(config))) throw new Error(localized($r('app.string.agent_invalid_model_service_configuration_11')));
  const keys: AgentProviderConfigKey[] = ['region', 'azureDeployment', 'azureApiVersion', 'cloudflareAccountId', 'cloudflareGatewayId'];
  let normalized: AgentProviderConfig = {};
  let populated: boolean = false;
  for (const key of keys) {
    const raw = agentConfigValue(config, key);
    if (typeof raw !== 'string') throw new Error(localized($r('app.string.agent_invalid_model_service_configuration_11')));
    const field = profile.configFields.find((item) => item.key === key);
    if (!field) { if (raw) throw new Error(localized($r('app.string.agent_this_provider_does_not_support_the_supplied_configuration_fields_12'))); continue; }
    const value = raw.trim() || field.defaultValue;
    if (!value && field.required) throw new Error(localized($r('app.string.agent_enter_field'), field.label));
    if (!value) continue;
    const valid = key === 'cloudflareAccountId' ? /^[a-fA-F0-9]{32}$/.test(value) :
      key === 'region' ? /^[a-z]{2}(?:-[a-z0-9]+)+-\d+$/.test(value) : /^[a-zA-Z0-9._-]{1,200}$/.test(value);
    if (!valid) throw new Error(localized($r('app.string.agent_invalid_field_format'), field.label));
    normalized = withAgentConfigValue(normalized, key, value); populated = true;
  }
  return populated ? normalized : undefined;
}
export function normalizeAgentAccountBaseUrl(provider: AgentProvider, value: string): string {
  if (value.trim()) return normalizeAgentBaseUrl(value);
  if (agentProviderProfiles().find((item) => item.id === provider)?.baseUrlRequired) throw new Error(localized($r('app.string.agent_enter_the_model_service_resource_endpoint_15')));
  return '';
}
export function agentCanKeepKey(input: AgentAccountInput, saved: AgentAccountInfo | undefined): boolean {
  if (!saved || saved.authType === 'oauth' || input.provider !== saved.provider) return false;
  try {
    return normalizeAgentAccountBaseUrl(input.provider, input.baseUrl) === saved.baseUrl &&
      JSON.stringify(normalizeAgentProviderConfig(input.provider, input.config)) === JSON.stringify(normalizeAgentProviderConfig(saved.provider, saved.config));
  } catch (_) { return false; }
}

export function copyAgentAccount(account: AgentAccountInfo): AgentAccountInfo {
  return { authType: account.authType, oauth: account.oauth ? { accountId: account.oauth.accountId,
    expiresAt: account.oauth.expiresAt, allowedHostIds: account.oauth.allowedHostIds.slice(), models: account.oauth.models?.slice() } : undefined,
    id: account.id, provider: account.provider, baseUrl: account.baseUrl,
    config: normalizeAgentProviderConfig(account.provider, account.config),
    credentialId: account.credentialId, validation: account.validation,
    validatedAt: account.validatedAt, createdAt: account.createdAt, updatedAt: account.updatedAt };
}

export function validAgentAccount(account: AgentAccountInfo): boolean {
  if (!account || typeof account.id !== 'string' || !/^[a-zA-Z0-9-]{1,100}$/.test(account.id) ||
    typeof account.provider !== 'string' || !validAgentProvider(account.provider) ||
    typeof account.baseUrl !== 'string' ||
    typeof account.credentialId !== 'string' || !/^[a-zA-Z0-9-]{1,100}$/.test(account.credentialId) ||
    (account.validation !== 'unverified' && account.validation !== 'verified' && account.validation !== 'failed') ||
    !Number.isFinite(account.createdAt) || account.createdAt < 0 ||
    !Number.isFinite(account.updatedAt) || account.updatedAt < account.createdAt ||
    !Number.isFinite(account.validatedAt) || account.validatedAt < 0) return false;
  if (account.authType !== undefined && account.authType !== 'apiKey' && account.authType !== 'oauth') return false;
  if (account.provider === 'openai-codex' || account.provider === 'openai' && account.authType === 'oauth') {
    const oauth = account.oauth;
    if (account.authType !== 'oauth' || !oauth || !/^agent-oauth-[a-zA-Z0-9-]{1,80}$/.test(account.credentialId) ||
      typeof oauth.accountId !== 'string' || !/^[a-zA-Z0-9_-]{1,200}$/.test(oauth.accountId) ||
      !Number.isSafeInteger(oauth.expiresAt) || oauth.expiresAt <= 0 || !Array.isArray(oauth.allowedHostIds) ||
      oauth.allowedHostIds.length > 100 || new Set<string>(oauth.allowedHostIds).size !== oauth.allowedHostIds.length ||
      oauth.allowedHostIds.some((id: string): boolean => typeof id !== 'string' || !/^[a-zA-Z0-9-]{1,100}$/.test(id) || id === 'local') ||
      account.baseUrl !== (account.provider === 'openai' ? 'https://api.openai.com/v1' : 'https://chatgpt.com/backend-api')) return false;
    if (account.provider === 'openai' && (!Array.isArray(oauth.models) || !oauth.models.length || oauth.models.length > 200 || oauth.models.some((id: string) => typeof id !== 'string' || !/^[A-Za-z0-9._:/-]{1,200}$/.test(id)))) return false;
  } else if (account.authType === 'oauth' || account.oauth !== undefined) return false;
  try { normalizeAgentProviderConfig(account.provider, account.config); return normalizeAgentAccountBaseUrl(account.provider, account.baseUrl) === account.baseUrl; } catch (_) { return false; }
}

export function agentAccountDirty(input: AgentAccountInput, saved: AgentAccountInfo | undefined, hasKey: boolean): boolean {
  if (hasKey) return true;
  if (!saved) return input.baseUrl !== defaultAgentBaseUrl(input.provider) ||
    JSON.stringify(copyAgentProviderConfig(input.config)) !== JSON.stringify(copyAgentProviderConfig(defaultAgentProviderConfig(input.provider)));
  return !agentCanKeepKey(input, saved);
}

/** Shared by the composer and sender so an implicit initial choice always matches the request. */
export function agentSessionModelId(account: AgentAccountInfo, selected: string = ''): string {
  return selected || (account.provider === 'openai' && account.authType === 'oauth' ? agentAccountModels(account)[0]?.id ?? '' : defaultAgentModel(account.provider));
}

export const AGENT_THINKING_LEVELS: string[] = ['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'];
export function validAgentThinkingLevel(level: string): boolean { return AGENT_THINKING_LEVELS.includes(level); }
export function agentThinkingLabel(level: string): string {
  if (level === 'off') return localized($r('app.string.agent_off_16'));
  if (level === 'minimal') return localized($r('app.string.agent_minimal_17'));
  if (level === 'low') return localized($r('app.string.agent_low_18'));
  if (level === 'medium') return localized($r('app.string.agent_medium_19'));
  if (level === 'high') return localized($r('app.string.agent_high_20'));
  if (level === 'xhigh') return localized($r('app.string.agent_very_high_21'));
  if (level === 'max') return localized($r('app.string.agent_maximum_22'));
  return localized($r('app.string.agent_default_23'));
}
export function agentSupportsFastMode(provider: string, modelId: string): boolean {
  return agentProviderProfiles().find((profile) => profile.id === provider)?.models.find((model: AgentProviderModel) => model.id === modelId)?.supportsFastMode === true;
}

export function agentThinkingLevels(provider: AgentProvider, modelId: string): string[] {
  return agentProviderModels(provider).find((model: AgentProviderModel) => model.id === modelId)?.thinkingLevels ?? [];
}
/** Match the pinned Pi clamp: use the next supported level, or the nearest lower one. */
export function agentModelThinkingLevel(provider: AgentProvider, modelId: string, requested: string = 'off'): string {
  const levels = agentThinkingLevels(provider, modelId);
  if (levels.includes(requested)) return requested;
  const index = AGENT_THINKING_LEVELS.indexOf(requested);
  if (index >= 0) {
    for (let next = index + 1; next < AGENT_THINKING_LEVELS.length; next++) {
      if (levels.includes(AGENT_THINKING_LEVELS[next])) return AGENT_THINKING_LEVELS[next];
    }
    for (let previous = index - 1; previous >= 0; previous--) {
      if (levels.includes(AGENT_THINKING_LEVELS[previous])) return AGENT_THINKING_LEVELS[previous];
    }
  }
  return levels[0] ?? 'off';
}
