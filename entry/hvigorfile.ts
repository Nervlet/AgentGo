import { hapTasks, OhosAppContext, OhosHapContext, OhosPluginId } from '@ohos/hvigor-ohos-plugin';
import { hvigor, HvigorNode, HvigorPlugin } from '@ohos/hvigor';
import { spawnSync } from 'node:child_process';
import path from 'node:path';
import { profileAllowsTaskPet, taskPetManifest } from '../scripts/task-pet-profile.mjs';

function taskPetPermission(): HvigorPlugin {
  return { pluginId: 'agentgo.taskPetPermission', apply(node: HvigorNode): void {
    node.afterNodeEvaluate((): void => {
      const project = hvigor.getRootNode().getContext(OhosPluginId.OHOS_APP_PLUGIN) as OhosAppContext;
      const context = node.getContext(OhosPluginId.OHOS_HAP_PLUGIN) as OhosHapContext;
      const product = project.getCurrentProduct(), profile = project.getBuildProfileOpt();
      const selected = profile.app?.products?.find(item => item.name === product.getProductName());
      const material = profile.app?.signingConfigs?.find(item => item.name === selected?.signingConfig)?.material;
      let enabled = false;
      if (material?.profile) {
        const decoded = spawnSync('openssl', ['cms', '-verify', '-inform', 'DER', '-in',
          path.resolve(project.getProjectPath(), material.profile), '-noverify'], { encoding: 'utf8', maxBuffer: 2 * 1024 * 1024 });
        try { if (decoded.status === 0) enabled = profileAllowsTaskPet(JSON.parse(decoded.stdout), product.getBundleName()); }
        catch (_) { enabled = false; }
      }
      // Unsupported ACLs otherwise prevent the whole app from installing, including the desktop card.
      context.setModuleJsonOpt(taskPetManifest(context.getModuleJsonOpt(), enabled));
      if (!enabled) console.info('Task pet disabled: signing Profile has no valid FLOAT_VIEW ACL; desktop cards remain enabled.');
    });
  } };
}

export default {
  system: hapTasks,
  plugins: [taskPetPermission()]
}
