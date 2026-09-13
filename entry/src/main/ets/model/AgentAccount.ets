import { AGENT_PROVIDER_PROFILES, AgentProviderModel } from './AgentProviderCatalog';

// Legacy IDs are readable only, so an upgrade cannot strand saved encrypted credentials.
export type AgentProvider = 'deepseek' | 'moonshotai-cn' | 'kimi-coding' | 'minimax-cn' |
  'zai-coding-cn' | 'qwen-token-plan-cn' | 'xiaomi' | 'xiaomi-token-plan-cn' | 'ant-ling' |
  'anthropic' | 'openai' | 'openai-compatible';
export const DEFAULT_AGENT_PROVIDER: AgentProvider = 'deepseek';
export type AgentAccountValidation = 'unverified' | 'verified' | 'failed';

/** Public configuration only. API keys belong exclusively to CredentialVault. */
export interface AgentAccountInfo {
  id: string;
  name: string;
  provider: AgentProvider;
  baseUrl: string;
  model: string;
  credentialId: string;
  validation: AgentAccountValidation;
  validatedAt: number;
  createdAt: number;
  updatedAt: number;
}

export interface AgentAccountInput {
  id: string;
  name: string;
  provider: AgentProvider;
  baseUrl: string;
  model: string;
}

export interface AgentAccountStorage {
  read(): Promise<AgentAccountInfo[]>;
  write(accounts: AgentAccountInfo[]): Promise<void>;
}

export function agentProviderLabel(provider: AgentProvider): string {
  const profile = AGENT_PROVIDER_PROFILES.find((item) => item.id === provider);
  if (profile) return profile.label;
  if (provider === 'anthropic') return 'Anthropic';
  if (provider === 'openai') return 'OpenAI';
  return 'OpenAI 兼容服务';
}

export function defaultAgentBaseUrl(provider: AgentProvider): string {
  return AGENT_PROVIDER_PROFILES.find((item) => item.id === provider)?.baseUrl ?? '';
}

export function defaultAgentModel(provider: AgentProvider): string {
  return AGENT_PROVIDER_PROFILES.find((item) => item.id === provider)?.defaultModel ?? '';
}

export function agentProviderModels(provider: AgentProvider): AgentProviderModel[] {
  return AGENT_PROVIDER_PROFILES.find((item) => item.id === provider)?.models ?? [];
}

export function agentProviderHint(provider: AgentProvider): string {
  return AGENT_PROVIDER_PROFILES.find((item) => item.id === provider)?.keyHint ?? '该服务暂不支持。请选择国内供应商并重新填写 Key，或删除旧账号。';
}

export function agentSupportsValidation(provider: AgentProvider): boolean {
  return AGENT_PROVIDER_PROFILES.find((item) => item.id === provider)?.validationSupported ?? false;
}

export function agentValidationLabel(account: AgentAccountInfo): string {
  if (!validAgentProvider(account.provider)) return '暂不支持 · 请更换供应商';
  if (account.validation === 'verified') return '模型列表验证通过';
  if (account.validation === 'failed') return '验证未通过';
  return '已保存 · 未验证';
}

export function validAgentProvider(provider: string): boolean {
  return AGENT_PROVIDER_PROFILES.some((item) => item.id === provider);
}

export function storedAgentProvider(provider: string): boolean {
  return validAgentProvider(provider) || provider === 'anthropic' || provider === 'openai' || provider === 'openai-compatible';
}

/** Reject credentials in URLs. Plain HTTP is reserved for loopback services on the SSH host. */
export function normalizeAgentBaseUrl(value: string): string {
  const normalized = value.trim().replace(/\/+$/, '');
  const match = /^(https?):\/\/(\[[a-fA-F0-9:]+\]|[a-zA-Z0-9.-]+)(?::([0-9]{1,5}))?(\/[^\s?#]*)?$/.exec(normalized);
  if (!match || normalized.length > 2048 || /[\\\u0000-\u0020\u007f]/.test(normalized)) {
    throw new Error('服务地址需为完整 URL，且不能包含账号、Key、查询参数或片段');
  }
  const host = match[2].toLowerCase();
  if (match[3] && (Number(match[3]) < 1 || Number(match[3]) > 65535)) throw new Error('服务地址的端口无效');
  if (match[1] !== 'https' && host !== 'localhost' && host !== '127.0.0.1' && host !== '[::1]') {
    throw new Error('模型服务请使用 HTTPS；HTTP 仅支持远端机器的本地回环地址');
  }
  return normalized;
}

export function copyAgentAccount(account: AgentAccountInfo): AgentAccountInfo {
  return { id: account.id, name: account.name, provider: account.provider, baseUrl: account.baseUrl,
    model: account.model, credentialId: account.credentialId, validation: account.validation,
    validatedAt: account.validatedAt, createdAt: account.createdAt, updatedAt: account.updatedAt };
}

export function validAgentAccount(account: AgentAccountInfo): boolean {
  if (!account || typeof account.id !== 'string' || !/^[a-zA-Z0-9-]{1,100}$/.test(account.id) ||
    typeof account.name !== 'string' || !account.name.trim() || account.name.length > 80 ||
    typeof account.provider !== 'string' || !storedAgentProvider(account.provider) ||
    typeof account.baseUrl !== 'string' || typeof account.model !== 'string' || !account.model.trim() ||
    account.model.length > 200 || /[\u0000-\u001f\u007f]/.test(account.model) ||
    typeof account.credentialId !== 'string' || !/^[a-zA-Z0-9-]{1,100}$/.test(account.credentialId) ||
    (account.validation !== 'unverified' && account.validation !== 'verified' && account.validation !== 'failed') ||
    !Number.isFinite(account.createdAt) || account.createdAt < 0 ||
    !Number.isFinite(account.updatedAt) || account.updatedAt < account.createdAt ||
    !Number.isFinite(account.validatedAt) || account.validatedAt < 0) return false;
  try { return normalizeAgentBaseUrl(account.baseUrl) === account.baseUrl; } catch (_) { return false; }
}

export function agentAccountDirty(input: AgentAccountInput, saved: AgentAccountInfo | undefined, hasKey: boolean): boolean {
  if (hasKey) return true;
  if (!saved) return input.name.trim().length > 0 || input.model !== defaultAgentModel(DEFAULT_AGENT_PROVIDER) ||
    input.provider !== DEFAULT_AGENT_PROVIDER || input.baseUrl !== defaultAgentBaseUrl(DEFAULT_AGENT_PROVIDER);
  return input.name.trim() !== saved.name || input.provider !== saved.provider ||
    input.baseUrl.trim().replace(/\/+$/, '') !== saved.baseUrl || input.model.trim() !== saved.model;
}
