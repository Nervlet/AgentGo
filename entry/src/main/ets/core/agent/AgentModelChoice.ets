import { AgentAccountInfo, AgentProvider, agentModelThinkingLevel, agentSupportsFastMode, validAgentProvider, normalizeAgentProviderConfig,
  normalizeAgentBaseUrl } from './AgentAccount';
import { AgentModel } from './AgentProtocol';
import { modelChoiceAvailable } from './AgentProviderPolicy';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
export function oauthAccountSubject(accountId: string): string {
  const data = new Uint8Array(accountId.length);
  for (let index = 0; index < accountId.length; index++) data[index] = accountId.charCodeAt(index);
  const digest = cryptoFramework.createMd('SHA256'); digest.updateSync({ data });
  return Array.from(digest.digestSync().data).map((byte: number): string => byte.toString(16).padStart(2, '0')).join('');
}

export function modelForAccount(account: AgentAccountInfo, modelId: string,
  thinkingLevel?: string, fastMode: boolean = false): AgentModel {
  return { provider: account.provider, modelId, baseUrl: account.baseUrl, config: account.config,
    accountSubject: account.authType === 'oauth' && account.oauth?.accountId ? oauthAccountSubject(account.oauth.accountId) : undefined,
    thinkingLevel: agentModelThinkingLevel(account.provider, modelId, thinkingLevel),
    fastMode: fastMode && agentSupportsFastMode(account.provider, modelId) };
}
export function accountForModel(accounts: AgentAccountInfo[], model: AgentModel): AgentAccountInfo | undefined {
  if (!modelChoiceAvailable(model)) return undefined;
  return accounts.find((account: AgentAccountInfo) => account.provider === model.provider && (account.baseUrl ?? '') === (model.baseUrl ?? '') &&
    JSON.stringify(account.config ?? {}) === JSON.stringify(model.config ?? {}) &&
    (!model.accountSubject || account.authType === 'oauth' && !!account.oauth?.accountId &&
      oauthAccountSubject(account.oauth.accountId) === model.accountSubject));
}
export function sameModelChoice(left: AgentModel | undefined, right: AgentModel | undefined): boolean {
  if (!left || !right) return left === right;
  return JSON.stringify([left.provider,left.modelId,left.baseUrl ?? '',left.config ?? null,
    left.thinkingLevel ?? '',left.fastMode === true,left.accountSubject ?? '']) ===
    JSON.stringify([right.provider,right.modelId,right.baseUrl ?? '',right.config ?? null,
      right.thinkingLevel ?? '',right.fastMode === true,right.accountSubject ?? '']);
}
export function validModelChoice(model: AgentModel | undefined): boolean {
  try {
    if (model?.config !== undefined) {
      if (Object.keys(model.config).some((key: string) =>
        !['region','azureDeployment','azureApiVersion','cloudflareAccountId','cloudflareGatewayId'].includes(key))) return false;
      normalizeAgentProviderConfig(model.provider as AgentProvider, model.config);
    }
    if (model?.baseUrl) normalizeAgentBaseUrl(model.baseUrl);
  } catch (_) { return false; }
  return model === undefined || !!model && !Object.keys(model).some((key: string) =>
    !['provider','modelId','baseUrl','config','accountSubject','thinkingLevel','fastMode'].includes(key)) &&
    typeof model.provider === 'string' && validAgentProvider(model.provider) &&
    typeof model.modelId === 'string' && !!model.modelId && model.modelId.length <= 200 &&
    (model.baseUrl === undefined || typeof model.baseUrl === 'string' && model.baseUrl.length <= 2048) &&
    (model.accountSubject === undefined || typeof model.accountSubject === 'string' &&
      model.provider === 'openai-codex' && /^[a-f0-9]{64}$/.test(model.accountSubject)) &&
    (model.thinkingLevel === undefined || ['off','minimal','low','medium','high','xhigh','max'].includes(model.thinkingLevel)) &&
    (model.fastMode === undefined || typeof model.fastMode === 'boolean');
}
