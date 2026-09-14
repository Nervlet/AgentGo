import { loadEts } from './ets-loader.mjs';
export const agentProviderCatalog = loadEts('entry/src/main/ets/core/agent/AgentProviderCatalog.ets');
export const agentAccountModel = loadEts('entry/src/main/ets/core/agent/AgentAccount.ets', {
  './AgentProviderCatalog': agentProviderCatalog
});
