import { common } from '@kit.AbilityKit';
import { AgentAccountInfo, agentAccountModels, defaultAgentModel, validAgentProvider } from './AgentAccount';
import { AgentModel } from './AgentProtocol';
import { modelForAccount, validModelChoice } from './AgentModelChoice';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';
import { SyncChanges } from '../sync/SyncChanges';
import { localized } from '../../shared/i18n/Localization';

export interface DefaultModelPreference { model?: AgentModel; }
/** Public model preference only. Login tokens and authorization scopes remain device-owned. */
export class AgentModelPreferences {
  private static path: string = '';
  private static choice: AgentModel | undefined = undefined;
  static configure(context: common.UIAbilityContext): void {
    if (AgentModelPreferences.path) return;
    const path = context.filesDir + '/default-model.json';
    const saved = readSettingsFile(path, 8192);
    const choice = saved ? (JSON.parse(saved) as DefaultModelPreference).model : undefined;
    if (!validModelChoice(choice)) throw new Error(localized($r('app.string.agent_invalid_default_model')));
    AgentModelPreferences.path = path; AgentModelPreferences.choice = choice;
    const published: DefaultModelPreference = { model: choice };
    AppStorage.setOrCreate<DefaultModelPreference>('defaultAgentModel', published);
  }
  static get(): AgentModel | undefined {
    return AgentModelPreferences.choice ? JSON.parse(JSON.stringify(AgentModelPreferences.choice)) as AgentModel : undefined;
  }
  static resolve(accounts: AgentAccountInfo[]): AgentModel | undefined {
    const choice = AgentModelPreferences.get();
    if (choice) return choice;
    const configured = accounts.filter((account: AgentAccountInfo) => validAgentProvider(account.provider));
    if (configured.length !== 1) return undefined;
    const account = configured[0];
    return modelForAccount(account, defaultAgentModel(account.provider));
  }
  static save(choice: AgentModel | undefined): void {
    if (!validModelChoice(choice)) throw new Error(localized($r('app.string.agent_invalid_default_model')));
    const next = choice ? JSON.parse(JSON.stringify(choice)) as AgentModel : undefined;
    const published: DefaultModelPreference = { model: next };
    writeSettingsFile(AgentModelPreferences.path, JSON.stringify(published));
    AgentModelPreferences.choice = next;
    AppStorage.setOrCreate<DefaultModelPreference>('defaultAgentModel', published); SyncChanges.saved();
  }
  static fromAccount(account: AgentAccountInfo, modelId: string, thinkingLevel?: string, fastMode?: boolean): void {
    if (!agentAccountModels(account).some((model) => model.id === modelId)) throw new Error(localized($r('app.string.agent_invalid_default_model')));
    AgentModelPreferences.save(modelForAccount(account, modelId, thinkingLevel, fastMode));
  }
}
