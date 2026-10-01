import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

export function validateMembershipConfig(config, metadata = [], buildMode = 'release') {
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
  if (config.packageName !== 'com.nervlet.agentgo') throw new Error('membership.json: incorrect packageName');
  const productIds = [config.monthProductId, config.monthlyProductId, config.annualProductId].filter(Boolean);
  if (new Set(productIds).size !== productIds.length) throw new Error('membership.json: product IDs must be distinct');
  for (const name of ['app_id', 'client_id']) {
    const entry = metadata.find(item => item.name === name);
    if (!entry || typeof entry.value !== 'string' || !entry.value.trim() || /^(TODO|example|xxx)/i.test(entry.value)) {
      throw new Error('Configure Huawei ' + name + ' in entry/src/main/module.json5 before enabling membership');
    }
  }
  if (metadata.find(item => item.name === 'app_id').value !== config.appId) throw new Error('membership.json: appId must match app_id');
}
export async function validateMembershipBuild(product = 'default', buildMode = 'release') {
  const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
  const resourceRoot = product === 'dev' ? 'entry/src/dev/resources' : 'entry/src/main/resources';
  const config = JSON.parse(await readFile(path.join(root, resourceRoot, 'rawfile/membership.json'), 'utf8'));
  if (product === 'dev' && config.enabled) throw new Error('Dev 版暂不接入正式会员服务，membership.enabled 必须为 false。');
  // These manifests use the JSON subset of JSON5, like sync-build-versions.mjs.
  const module = JSON.parse(await readFile(path.join(root, 'entry/src/main/module.json5'), 'utf8'));
  validateMembershipConfig(config, module.module.metadata, buildMode);
}
