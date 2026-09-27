import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

export function validateMembershipConfig(config, metadata = []) {
  if (typeof config.enabled !== 'boolean') throw new Error('membership.json: enabled must be boolean');
  if (config.sandboxOnly !== undefined && typeof config.sandboxOnly !== 'boolean') throw new Error('membership.json: sandboxOnly must be boolean');
  if (!config.enabled) return;
  for (const key of ['serverUrl', 'privacyUrl', 'termsUrl']) {
    let url;
    try { url = new URL(config[key]); } catch { throw new Error('membership.json: configure ' + key); }
    if (url.protocol !== 'https:' || !url.hostname || url.username || url.password || url.hash || url.search ||
      ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname) || url.hostname.endsWith('.example')) {
      throw new Error('membership.json: ' + key + ' must be a public HTTPS URL without credentials, query or fragment');
    }
  }
  for (const name of ['app_id', 'client_id']) {
    const entry = metadata.find(item => item.name === name);
    if (!entry || typeof entry.value !== 'string' || !entry.value.trim() || /^(TODO|example|xxx)/i.test(entry.value)) {
      throw new Error('Configure Huawei ' + name + ' in entry/src/main/module.json5 before enabling membership');
    }
  }
}
export async function validateMembershipBuild(product = 'default') {
  const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
  const resourceRoot = product === 'dev' ? 'entry/src/dev/resources' : 'entry/src/main/resources';
  const config = JSON.parse(await readFile(path.join(root, resourceRoot, 'rawfile/membership.json'), 'utf8'));
  if (product === 'dev' && config.enabled) throw new Error('Dev 版暂不接入正式会员服务，membership.enabled 必须为 false。');
  // These manifests use the JSON subset of JSON5, like sync-build-versions.mjs.
  const module = JSON.parse(await readFile(path.join(root, 'entry/src/main/module.json5'), 'utf8'));
  validateMembershipConfig(config, module.module.metadata);
}
