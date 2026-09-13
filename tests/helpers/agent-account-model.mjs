import { loadEts } from './ets-loader.mjs';
export const agentProviderCatalog = loadEts('entry/src/main/ets/model/AgentProviderCatalog.ets');
export const agentAccountModel = loadEts('entry/src/main/ets/model/AgentAccount.ets', {
  './AgentProviderCatalog': agentProviderCatalog
});
