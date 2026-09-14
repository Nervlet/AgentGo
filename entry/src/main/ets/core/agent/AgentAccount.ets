import { AGENT_PROVIDER_PROFILES, AgentProviderModel } from './AgentProviderCatalog';

export type AgentProvider = 'deepseek' | 'moonshotai-cn' | 'kimi-coding' | 'minimax-cn' |
  'zai-coding-cn' | 'qwen-token-plan-cn' | 'xiaomi' | 'xiaomi-token-plan-cn' | 'ant-ling';
export const DEFAULT_AGENT_PROVIDER: AgentProvider = 'deepseek';
export type AgentAccountValidation = 'unverified' | 'verified' | 'failed';

/** Public configuration only. API keys belong exclusively to CredentialVault. */
export interface AgentAccountInfo {
  id: string;
  provider: AgentProvider;
  baseUrl: string;
  /** Initial choice for sessions created before model selection moved into chat. */
  model?: string;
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
}

export interface AgentAccountStorage {
  read(): Promise<AgentAccountInfo[]>;
  write(accounts: AgentAccountInfo[]): Promise<void>;
}

export function agentProviderLabel(provider: AgentProvider): string {
  return AGENT_PROVIDER_PROFILES.find((item) => item.id === provider)?.label ?? '未知供应商';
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
  return AGENT_PROVIDER_PROFILES.find((item) => item.id === provider)?.keyHint ?? '请选择有效的模型供应商';
}

export function agentSupportsValidation(provider: AgentProvider): boolean {
  return AGENT_PROVIDER_PROFILES.find((item) => item.id === provider)?.validationSupported ?? false;
}

export function agentValidationLabel(account: AgentAccountInfo): string {
  if (!validAgentProvider(account.provider)) return '供应商无效';
  if (account.validation === 'verified') return '模型列表验证通过';
  if (account.validation === 'failed') return '验证未通过';
  return '已保存 · 未验证';
}

export function validAgentProvider(provider: string): boolean {
  return AGENT_PROVIDER_PROFILES.some((item) => item.id === provider);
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
  return { id: account.id, provider: account.provider, baseUrl: account.baseUrl,
    model: typeof account.model === 'string' && agentProviderModels(account.provider).some((item) => item.id === account.model) ? account.model : undefined, credentialId: account.credentialId, validation: account.validation,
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
  try { return normalizeAgentBaseUrl(account.baseUrl) === account.baseUrl; } catch (_) { return false; }
}

export function agentAccountDirty(input: AgentAccountInput, saved: AgentAccountInfo | undefined, hasKey: boolean): boolean {
  if (hasKey) return true;
  if (!saved) return input.baseUrl !== defaultAgentBaseUrl(input.provider);
  return input.provider !== saved.provider ||
    input.baseUrl.trim().replace(/\/+$/, '') !== saved.baseUrl;
}

/** Shared by the composer and sender so an implicit initial choice always matches the request. */
export function agentSessionModelId(account: AgentAccountInfo, selected: string = ''): string {
  return selected || account.model || defaultAgentModel(account.provider);
}

export const AGENT_THINKING_LEVELS: string[] = ['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'];
export function validAgentThinkingLevel(level: string): boolean { return AGENT_THINKING_LEVELS.includes(level); }
export function agentThinkingLabel(level: string): string {
  if (level === 'off') return '关闭';
  if (level === 'minimal') return '极低';
  if (level === 'low') return '低';
  if (level === 'medium') return '中';
  if (level === 'high') return '高';
  if (level === 'xhigh') return '极高';
  if (level === 'max') return '最高';
  return '默认';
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
