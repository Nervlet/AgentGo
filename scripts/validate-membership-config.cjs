const { readFileSync } = require('node:fs');
const path = require('node:path');

function validateMembershipConfig(config, metadata = [], buildMode = 'release') {
  if (typeof config.enabled !== 'boolean') throw new Error('membership.json: enabled must be boolean');
  if (config.sandboxOnly !== undefined && typeof config.sandboxOnly !== 'boolean') throw new Error('membership.json: sandboxOnly must be boolean');
  if (!config.enabled) return;
  if ('serverUrl' in config) throw new Error('membership.json: serverUrl is not used by client-only IAP');
  // A debug sandbox may test the local trial and native environment before products exist.
  // Production and release builds still require the complete purchase configuration.
  const preparingSandbox = config.sandboxOnly === true && buildMode === 'debug';
  for (const key of ['privacyUrl', 'termsUrl']) {
    if (preparingSandbox && config[key] === '') continue;
    let url;
    try { url = new URL(config[key]); } catch { throw new Error('membership.json: configure ' + key); }
    if (url.protocol !== 'https:' || !url.hostname || url.username || url.password || url.hash ||
      ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname) || url.hostname.endsWith('.example')) {
      throw new Error('membership.json: ' + key + ' must be a public HTTPS URL without credentials or fragment');
    }
  }
  for (const key of ['appId', 'packageName', 'groupId', 'monthProductId', 'monthlyProductId', 'annualProductId']) {
    if (preparingSandbox && !['appId', 'packageName'].includes(key) && config[key] === '') continue;
    if (typeof config[key] !== 'string' || !config[key].trim() || config[key] !== config[key].trim() || /^(TODO|example|xxx)/i.test(config[key])) {
      throw new Error('membership.json: configure ' + key);
    }
  }
  if (!['com.nervlet.agentgo', 'com.nervlet.agentgo.dev'].includes(config.packageName)) throw new Error('membership.json: incorrect packageName');
  const productIds = [config.monthProductId, config.monthlyProductId, config.annualProductId].filter(Boolean);
  if (new Set(productIds).size !== productIds.length) throw new Error('membership.json: product IDs must be distinct');
  for (const name of ['app_id', 'client_id']) {
    const entry = metadata.find(item => item.name === name);
    if (!entry || typeof entry.value !== 'string' || !entry.value.trim() || /^(TODO|example|xxx)/i.test(entry.value)) {
      throw new Error('Configure Huawei ' + name + ' in the build manifest before enabling membership');
    }
  }
  if (metadata.find(item => item.name === 'app_id').value !== config.appId) throw new Error('membership.json: appId must match app_id');
}
function validateMembershipProduct(config, product, buildMode) {
  if (!['default', 'dev'].includes(product)) throw new Error('Unknown membership product: ' + product);
  const bundle = product === 'dev' ? 'com.nervlet.agentgo.dev' : 'com.nervlet.agentgo';
  if (config.packageName !== bundle) throw new Error('membership.json: packageName must match product ' + product);
  if (config.sandboxOnly !== (product === 'dev')) throw new Error('Dev requires sandbox payment; default requires production payment');
  if (product === 'dev' && buildMode !== 'debug') throw new Error('Dev sandbox requires debug build mode');
}

function membershipMetadata(config, metadata = []) {
  return [...metadata.filter(item => !['app_id', 'client_id'].includes(item.name)),
    { name: 'app_id', value: config.appId }, { name: 'client_id', value: config.appId }];
}

function validateMembershipProvision(config, profile) {
  if (!config.enabled) return;
  const identity = profile['bundle-info'];
  if (identity?.['bundle-name'] !== config.packageName || identity?.['app-identifier'] !== config.appId) {
    throw new Error('Membership appId/packageName must match the signing Profile');
  }
  if (!Object.hasOwn(profile['app-services-capabilities'] ?? {}, 'com.huawei.service.iap')) {
    throw new Error('Signing Profile is missing the IAP capability; regenerate it in AGC');
  }
  if (config.sandboxOnly && profile.type !== 'debug') throw new Error('Sandbox payment requires a debug signing Profile');
}

function validateMembershipBuild(product = 'default', buildMode = 'release',
  root = path.resolve(__dirname, '..')) {
  const resourceRoot = product === 'dev' ? 'entry/src/dev/resources' : 'entry/src/main/resources';
  const config = JSON.parse(readFileSync(path.join(root, resourceRoot, 'rawfile/membership.json'), 'utf8'));
  validateMembershipProduct(config, product, buildMode);
  // These manifests use the JSON subset of JSON5, like sync-build-versions.mjs.
  const module = JSON.parse(readFileSync(path.join(root, 'entry/src/main/module.json5'), 'utf8'));
  const metadata = membershipMetadata(config, module.module.metadata);
  validateMembershipConfig(config, metadata, buildMode);
  return { config, metadata };
}

function validateMembershipArtifact(manifest, packaged, expected, product, buildMode) {
  validateMembershipProduct(packaged, product, buildMode);
  validateMembershipConfig(packaged, manifest.module?.metadata, buildMode);
  if (manifest.app?.bundleName !== packaged.packageName || manifest.app?.debug !== (buildMode === 'debug') ||
    Object.keys(packaged).length !== Object.keys(expected).length ||
    Object.keys(expected).some(key => packaged[key] !== expected[key])) {
    throw new Error('Packaged membership identity or configuration differs from the selected product');
  }
}

module.exports = { validateMembershipConfig, validateMembershipProduct, membershipMetadata, validateMembershipProvision, validateMembershipBuild, validateMembershipArtifact };
