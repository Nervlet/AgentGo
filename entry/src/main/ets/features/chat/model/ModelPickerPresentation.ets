import { localized } from '../../../shared/i18n/Localization';
import { AgentAccountInfo, agentProviderLabel, agentProviderModels, agentAccountModels } from '../../../core/agent/AgentAccount';
import { AgentProviderModel } from '../../../core/agent/AgentProviderCatalog';

export interface ModelPickerGroup {
  accountId: string;
  provider: string;
  label: string;
  models: AgentProviderModel[];
}

// Presentation only: API IDs remain untouched when a selection is submitted.
export function modelDisplayName(name: string): string {
  return name.replace(/^deepseek-/i, 'DeepSeek ').replace(/^kimi-/i, 'Kimi ')
    .replace(/^qwen/i, 'Qwen').replace(/^glm-/i, 'GLM ')
    .replace(/-/g, ' ').replace(/\bv(\d)/g, 'V$1')
    .replace(/\bflash\b/gi, 'Flash').replace(/\bpro\b/gi, 'Pro')
    .replace(/\bvision\b/gi, 'Vision').replace(/\bexp\b/gi, localized($r('app.string.chat_experimental')));
}

export function modelPickerGroups(accounts: AgentAccountInfo[], query: string): ModelPickerGroup[] {
  const terms = query.trim().toLowerCase().split(/\s+/).filter((term: string) => term.length > 0);
  return accounts.map((account: AgentAccountInfo): ModelPickerGroup => {
    const label = agentProviderLabel(account.provider);
    const models = agentAccountModels(account).filter((model: AgentProviderModel) => {
      const haystack = (label + ' ' + account.provider + ' ' + model.id + ' ' + modelDisplayName(model.name)).toLowerCase();
      return terms.every((term: string) => haystack.includes(term));
    });
    return { accountId: account.id, provider: account.provider, label, models };
  }).filter((group: ModelPickerGroup) => group.models.length > 0);
}
