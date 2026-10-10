import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createHash } from 'node:crypto';
import { VERSION, NODE_VERSION } from './prepare-agent-runtime.mjs';
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export async function appSourceFingerprint(directory = root) {
  const files = [];
  const collect = async relative => {
    let info;
    try { info = await fs.lstat(path.join(directory, relative)); } catch (error) { if (error.code === 'ENOENT') return; throw error; }
    if (info.isDirectory()) {
      for (const name of (await fs.readdir(path.join(directory, relative))).sort()) await collect(path.join(relative, name));
    } else if (info.isFile() && /\.(?:ets|cpp|h|js|mjs|json|json5)$/.test(relative) && !relative.endsWith('/BuildVersions.ets')) files.push(relative);
  };
  for (const relative of ['AppScope', 'entry/src/main/ets', 'entry/src/main/cpp', 'entry/src/main/resources/base',
    'entry/src/main/resources/dark', 'entry/src/main/resources/rawfile/remote/manifest.json', 'entry/src/main/module.json5',
    'packages/mobile-agent/src', 'packages/mobile-agent/package-lock.json', 'packages/web-terminal/src', 'scripts/sync-build-versions.mjs']) await collect(relative);
  const hash = createHash('sha256');
  for (const relative of files.sort()) { hash.update(relative.split(path.sep).join('/') + '\0'); hash.update(await fs.readFile(path.join(directory, relative))); hash.update('\0'); }
  return hash.digest('hex');
}
export async function syncBuildVersions() {
  const read = async p => JSON.parse(await fs.readFile(path.join(root, p), 'utf8'));
  const app = (await read('AppScope/app.json5')).app;
  const mobile = await read('packages/mobile-agent/package.json');
  const remote = await read('packages/remote/package.json');
  if (remote.version !== VERSION) throw Error('远程运行包版本未同步');
  const values = { appVersion: app.versionName, appBuild: String(app.versionCode), appSourceSha256: await appSourceFingerprint(),
    mobilePiDurable: mobile.dependencies['@earendil-works/pi-durable'],
    mobilePiAi: mobile.dependencies['@earendil-works/pi-ai'],
    remotePi: remote.dependencies['@earendil-works/pi-coding-agent'], remoteRuntime: VERSION, remoteNode: NODE_VERSION };
  const output = '// Generated from release metadata by scripts/sync-build-versions.mjs.\nexport class BuildVersions {\n' +
    Object.entries(values).map(([key, value]) => '  static readonly ' + key + ': string = ' + JSON.stringify(value) + ';').join('\n') + '\n}\n';
  await fs.writeFile(path.join(root, 'entry/src/main/ets/features/settings/model/BuildVersions.ets'), output);
  return values;
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await syncBuildVersions();
