const { readFileSync } = require('node:fs');
const path = require('node:path');

function validateAppIdentityConfig(config, metadata = []) {
  for (const key of ['appId', 'packageName']) {
    if (typeof config[key] !== 'string' || !config[key].trim() || config[key] !== config[key].trim() || /^(TODO|example|xxx)/i.test(config[key])) {
      throw new Error('app-identity.json: configure ' + key);
    }
  }
  for (const name of ['app_id', 'client_id']) {
    if (metadata.find(item => item.name === name)?.value !== config.appId) {
      throw new Error('app-identity.json: appId must match ' + name);
    }
  }
}

function validateAppIdentityProduct(config, product, buildMode) {
  if (!['default', 'dev'].includes(product)) throw new Error('Unknown application product: ' + product);
  const bundle = product === 'dev' ? 'com.nervlet.agentgo.dev' : 'com.nervlet.agentgo';
  if (config.packageName !== bundle) throw new Error('app-identity.json: packageName must match product ' + product);
  if (product === 'dev' && buildMode !== 'debug') throw new Error('Dev requires debug build mode');
}

function appIdentityMetadata(config, metadata = []) {
  return [...metadata.filter(item => !['app_id', 'client_id'].includes(item.name)),
    { name: 'app_id', value: config.appId }, { name: 'client_id', value: config.appId }];
}

function validateAppIdentityProvision(config, profile) {
  const identity = profile['bundle-info'];
  if (identity?.['bundle-name'] !== config.packageName || identity?.['app-identifier'] !== config.appId) {
    throw new Error('Application appId/packageName must match the signing Profile');
  }
  if (config.packageName.endsWith('.dev') && profile.type !== 'debug') throw new Error('Dev requires a debug signing Profile');
}

function validateAppIdentityBuild(product = 'default', buildMode = 'release', root = path.resolve(__dirname, '..')) {
  const resourceRoot = product === 'dev' ? 'entry/src/dev/resources' : 'entry/src/main/resources';
  const config = JSON.parse(readFileSync(path.join(root, resourceRoot, 'rawfile/app-identity.json'), 'utf8'));
  validateAppIdentityProduct(config, product, buildMode);
  // These manifests use the JSON subset of JSON5, like sync-build-versions.mjs.
  const module = JSON.parse(readFileSync(path.join(root, 'entry/src/main/module.json5'), 'utf8'));
  const metadata = appIdentityMetadata(config, module.module.metadata);
  validateAppIdentityConfig(config, metadata);
  return { config, metadata };
}

function validateAppIdentityArtifact(manifest, packaged, expected, product, buildMode) {
  validateAppIdentityProduct(packaged, product, buildMode);
  validateAppIdentityConfig(packaged, manifest.module?.metadata);
  if (manifest.app?.bundleName !== packaged.packageName || manifest.app?.debug !== (buildMode === 'debug') ||
    Object.keys(packaged).length !== Object.keys(expected).length ||
    Object.keys(expected).some(key => packaged[key] !== expected[key])) {
    throw new Error('Packaged application identity differs from the selected product');
  }
}

module.exports = { validateAppIdentityConfig, validateAppIdentityProduct, appIdentityMetadata, validateAppIdentityProvision, validateAppIdentityBuild, validateAppIdentityArtifact };
