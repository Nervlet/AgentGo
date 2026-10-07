import { loadEts } from './ets-loader.mjs';
const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
export const applicationHosts = loadEts('entry/src/main/ets/core/application/ApplicationHosts.ets', {
  '../workspace/Onboarding': loadEts('entry/src/main/ets/core/workspace/Onboarding.ets', { './WorkbenchModels': model }),
  '../ssh/HostProfile': loadEts('entry/src/main/ets/core/ssh/HostProfile.ets'),
  '../ssh/HostRemoval': loadEts('entry/src/main/ets/core/ssh/HostRemoval.ets')
});
