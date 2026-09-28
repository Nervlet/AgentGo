export const DEV_BUNDLE = 'com.nervlet.agentgo.dev';

export function parseBuildArguments(args) {
  let product = 'default', compileOnly = false, buildMode = 'debug';
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--compile-only') compileOnly = true;
    else if (args[i] === '--product' && ['default', 'dev'].includes(args[i + 1])) product = args[++i];
    else if (args[i] === '--build-mode' && ['debug', 'release'].includes(args[i + 1])) buildMode = args[++i];
    else throw new Error('Usage: node scripts/build-hap.mjs [--product default|dev] [--build-mode debug|release] [--compile-only]');
  }
  if (product === 'dev' && buildMode !== 'debug') throw new Error('Dev product requires debug build mode');
  return { product, target: product, compileOnly, buildMode };
}

export function validateDevProduct(profile) {
  const product = profile.app?.products?.find(item => item.name === 'dev');
  if (product?.bundleName !== DEV_BUNDLE) throw new Error(`dev product 必须使用 ${DEV_BUNDLE}，请更新 build-profile.json5。`);
  if (!profile.modules?.find(item => item.name === 'entry')?.targets?.some(item => item.name === 'dev' && item.applyToProducts?.includes('dev'))) {
    throw new Error('请在 build-profile.json5 中将 entry@dev 关联到 dev product。');
  }
}

export function validateDevManifest(manifest) {
  if (manifest.app?.bundleName !== DEV_BUNDLE || manifest.app?.debug !== true || manifest.module?.name !== 'entry') {
    throw new Error(`只允许安装 ${DEV_BUNDLE} 的 entry 调试包；稳定版及其他包均被拒绝。`);
  }
  return manifest;
}

export function validateDevProvision(profile) {
  if (profile.type !== 'debug' || profile['bundle-info']?.['bundle-name'] !== DEV_BUNDLE) {
    throw new Error(`Dev 签名 Profile 必须是 ${DEV_BUNDLE} 的调试授权，不能复用稳定版 Profile。`);
  }
}
