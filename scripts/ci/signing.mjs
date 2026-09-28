import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import JSON5 from 'json5';
import { currentPlan } from './release-plan.mjs';
import { validateSdkSource } from './setup-harmony.mjs';
import { resolveToolchain } from '../harmony-toolchain.mjs';
import { loadPasswordDecoder } from './sdk-passwords.mjs';

const root = path.resolve(import.meta.dirname, '../..');
const limit = 48 * 1024;
export function validateSigningBundle(text) {
  if (!text || Buffer.byteLength(text) > limit) throw Error('HARMONY_SIGNING_BUNDLE is missing or exceeds GitHub Secret size limit');
  let bundle;
  try { bundle = JSON.parse(text); } catch { throw Error('HARMONY_SIGNING_BUNDLE must be exported signing JSON'); }
  if (bundle?.format !== 1 || typeof bundle.keyAlias !== 'string' || !bundle.keyAlias || /[\r\n\0]/.test(bundle.keyAlias) ||
    !/^(?:[a-fA-F0-9]{2}){16,}$/.test(bundle.storePassword ?? '') || !/^(?:[a-fA-F0-9]{2}){16,}$/.test(bundle.keyPassword ?? '') ||
    !bundle.files || Array.isArray(bundle.files) || typeof bundle.files !== 'object') throw Error('Invalid encrypted signing configuration');
  const entries = Object.entries(bundle.files);
  if (entries.length > 32) throw Error('Too many signing files');
  for (const [name, data] of entries) {
    if ((!['store.p12', 'certificate.cer', 'profile.p7b'].includes(name) && !/^material\/(?:[A-Za-z0-9._-]+\/){1,3}[A-Za-z0-9._-]+$/.test(name)) ||
      name.split('/').some(part => part === '.' || part === '..') || typeof data !== 'string' || !data ||
      Buffer.from(data, 'base64').toString('base64') !== data) throw Error('Invalid signing file path or encoding');
  }
  for (const required of ['store.p12', 'certificate.cer', 'profile.p7b']) if (!Object.hasOwn(bundle.files, required)) throw Error('Missing signing file: ' + required);
  for (const part of ['fd', 'ac', 'ce']) if (!entries.some(([name]) => name.startsWith('material/' + part + '/'))) throw Error('Missing Hvigor password material: ' + part);
  return bundle;
}
export function stageSigning(bundle, directory) {
  fs.mkdirSync(directory, { mode: 0o700 }); // Refuse pre-existing directories/symlinks.
  for (const [name, bytes] of Object.entries(bundle.files)) {
    const file = path.join(directory, name);
    fs.mkdirSync(path.dirname(file), { recursive: true, mode: 0o700 });
    fs.writeFileSync(file, Buffer.from(bytes, 'base64'), { flag: 'wx', mode: 0o600 });
  }
  return { name: 'ci', type: 'HarmonyOS', material: { storeFile: path.join(directory, 'store.p12'),
    certpath: path.join(directory, 'certificate.cer'), profile: path.join(directory, 'profile.p7b'),
    keyAlias: bundle.keyAlias, storePassword: bundle.storePassword, keyPassword: bundle.keyPassword,
    signAlg: 'SHA256withECDSA' } };
}
export function decodeProvision(bytes) {
  const decoded = spawnSync('openssl', ['cms', '-verify', '-inform', 'DER', '-noverify'],
    { input: bytes, encoding: 'utf8', maxBuffer: 2 * 1024 * 1024 });
  if (decoded.status !== 0) throw Error('Cannot decode signing profile with OpenSSL CMS');
  return JSON.parse(decoded.stdout);
}
export function validateProvision(profile, plan, now = Date.now()) {
  if (profile.type !== (plan.preview ? 'debug' : 'release') || profile['bundle-info']?.['bundle-name'] !== plan.bundle)
    throw Error('Signing profile does not match the selected bundle and debug/release type');
  const expiry = profile.validity?.['not-after'];
  const start = profile.validity?.['not-before'] ?? 0;
  if (!Number.isFinite(expiry) || !Number.isFinite(start) || start * 1000 > now || expiry * 1000 <= now)
    throw Error('Signing profile expired, not yet valid or missing validity');
}
function mask(value) {
  if (value) console.log('::add-mask::' + String(value).replaceAll('%', '%25').replaceAll('\r', '%0D').replaceAll('\n', '%0A'));
}
export function packSigning(profile, product, baseDirectory) {
  const item = profile.app?.products?.find(item => item.name === product);
  const config = profile.app?.signingConfigs?.find(config => config.name === item?.signingConfig);
  if (!config?.material || config.type !== 'HarmonyOS') throw Error('Product needs an existing HarmonyOS Hvigor signingConfig');
  if (config.material.signAlg && config.material.signAlg !== 'SHA256withECDSA') throw Error('CI currently requires SHA256withECDSA signing');
  const material = config.material, files = {};
  const store = path.resolve(baseDirectory, material.storeFile);
  const copy = (file, name) => {
    if (!fs.lstatSync(file).isFile()) throw Error('Signing input must be a regular file');
    files[name] = fs.readFileSync(file).toString('base64');
  };
  copy(store, 'store.p12'); copy(path.resolve(baseDirectory, material.certpath), 'certificate.cer');
  copy(path.resolve(baseDirectory, material.profile), 'profile.p7b');
  const walk = (directory, relative) => {
    if (!fs.lstatSync(directory).isDirectory()) throw Error('Signing material must not contain symlinks');
    for (const name of fs.readdirSync(directory).filter(name => name !== '.DS_Store')) {
      const file = path.join(directory, name), target = relative + '/' + name;
      if (fs.lstatSync(file).isDirectory()) walk(file, target); else copy(file, target);
    }
  };
  walk(path.join(path.dirname(store), 'material'), 'material');
  const text = JSON.stringify({ format: 1, keyAlias: material.keyAlias, storePassword: material.storePassword, keyPassword: material.keyPassword, files });
  validateSigningBundle(text);
  return text;
}
async function main() {
  const [action, product, output, configFile, ...extra] = process.argv.slice(2);
  if (action === 'pack' && ['dev', 'default'].includes(product) && output && !extra.length) {
    const destination = path.resolve(output), parent = fs.realpathSync(path.dirname(destination));
    const workspace = fs.realpathSync(root);
    if (parent === workspace || parent.startsWith(workspace + path.sep)) throw Error('Export signing Secrets outside the repository');
    const profileFile = path.resolve(configFile ?? path.join(root, 'build-profile.json5'));
    const profile = JSON5.parse(fs.readFileSync(profileFile, 'utf8'));
    const text = packSigning(profile, product, path.dirname(profileFile));
    const bundle = validateSigningBundle(text);
    validateProvision(decodeProvision(Buffer.from(bundle.files['profile.p7b'], 'base64')),
      { preview: product === 'dev', bundle: product === 'dev' ? 'com.nervlet.agentgo.dev' : 'com.nervlet.agentgo' });
    fs.writeFileSync(destination, text + '\n', { flag: 'wx', mode: 0o600 });
    console.log('Signing Secret exported to a private file; do not print or commit it.');
    return;
  }
  if (extra.length || product || output || configFile || !['preflight', 'configure'].includes(action) || process.env.GITHUB_ACTIONS !== 'true')
    throw Error('Usage: signing.mjs pack dev|default /private/output.json [private-build-profile.json5]; CI: preflight|configure');
  const plan = currentPlan();
  validateSdkSource(process.env.HARMONY_CLT_URL, process.env.HARMONY_CLT_SHA256);
  const bundle = validateSigningBundle(process.env.HARMONY_SIGNING_BUNDLE);
  validateProvision(decodeProvision(Buffer.from(bundle.files['profile.p7b'], 'base64')), plan);
  if (action === 'preflight') { console.log('Signing Secret and SDK variables are configured'); return; }
  if (!process.env.RUNNER_TEMP) throw Error('Configure signing only in a fresh CI checkout');
  const profileFile = path.join(root, 'build-profile.json5');
  const profile = JSON5.parse(fs.readFileSync(path.join(root, 'build-profile.example.json5'), 'utf8'));
  if (fs.existsSync(profileFile) && (!fs.lstatSync(profileFile).isFile() ||
    JSON.stringify(JSON5.parse(fs.readFileSync(profileFile, 'utf8'))) !== JSON.stringify(profile)))
    throw Error('Refusing to overwrite existing local signing configuration');
  const directory = path.join(process.env.RUNNER_TEMP, 'agentgo-signing');
  const config = stageSigning(bundle, directory);
  try {
    // Hvigor requires encrypted passwords + their original material directory. Mask decrypted
    // passwords too, before any build command can log a signing failure (SDK 6.1 implementation).
    const { hvigor } = resolveToolchain();
    const decodePassword = loadPasswordDecoder(path.resolve(path.dirname(hvigor), '../hvigor-ohos-plugin/src/utils/decipher-util.js'));
    for (const field of ['storePassword', 'keyPassword']) {
      mask(bundle[field]); mask(decodePassword(directory, bundle[field], field));
    }
    profile.app.signingConfigs = [config];
    profile.app.products.find(item => item.name === plan.product).signingConfig = config.name;
    fs.writeFileSync(profileFile, JSON.stringify(profile, null, 2) + '\n', { mode: 0o600 });
    fs.chmodSync(profileFile, 0o600);
    const appFile = path.join(root, 'AppScope/app.json5'), app = JSON5.parse(fs.readFileSync(appFile, 'utf8'));
    app.app.versionName = plan.versionName; app.app.versionCode = plan.versionCode;
    fs.writeFileSync(appFile, JSON.stringify(app, null, 2) + '\n');
    fs.writeFileSync(path.join(process.env.RUNNER_TEMP, 'agentgo-release-plan.json'), JSON.stringify(plan));
  } catch (error) {
    fs.rmSync(directory, { recursive: true, force: true });
    throw error;
  }
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try { await main(); } catch (error) { console.error(error.message); process.exitCode = 1; }
}
