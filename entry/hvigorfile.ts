import { hapTasks, OhosAppContext, OhosHapContext, OhosPluginId } from '@ohos/hvigor-ohos-plugin';
import { getNode, hvigor } from '@ohos/hvigor';
import { validateMembershipBuild } from '../scripts/validate-membership-config.cjs';

hvigor.nodesEvaluated(() => {
  const app = hvigor.getRootNode().getContext(OhosPluginId.OHOS_APP_PLUGIN) as OhosAppContext;
  const hap = getNode(__filename).getContext(OhosPluginId.OHOS_HAP_PLUGIN) as OhosHapContext;
  const { config, metadata } = validateMembershipBuild(
    app.getCurrentProduct().getProductName(), app.getBuildMode(), app.getProjectPath());
  if (app.getCurrentProduct().getBundleName() !== config.packageName) {
    throw new Error('Membership packageName must match the selected build product');
  }
  const manifest = hap.getModuleJsonOpt();
  manifest.module.metadata = metadata;
  hap.setModuleJsonOpt(manifest);
});

export default {
  system: hapTasks,
  plugins: []
}
