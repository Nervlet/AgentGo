import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { VERSION, NODE_VERSION } from './prepare-agent-runtime.mjs';
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export async function syncBuildVersions() {
  const read = async p => JSON.parse(await fs.readFile(path.join(root, p), 'utf8'));
  const app = (await read('AppScope/app.json5')).app;
  const mobile = await read('packages/mobile-agent/package.json');
  const remote = await read('packages/remote/package.json');
  if (remote.version !== VERSION) throw Error('远程运行包版本未同步');
  const values = { appVersion: app.versionName, appBuild: String(app.versionCode),
    mobilePiDurable: mobile.dependencies['@earendil-works/pi-durable'],
    mobilePiAi: mobile.dependencies['@earendil-works/pi-ai'],
    remotePi: remote.dependencies['@earendil-works/pi-coding-agent'], remoteRuntime: VERSION, remoteNode: NODE_VERSION };
  const output = '// Generated from release metadata by scripts/sync-build-versions.mjs.\nexport class BuildVersions {\n' +
    Object.entries(values).map(([key, value]) => '  static readonly ' + key + ': string = ' + JSON.stringify(value) + ';').join('\n') + '\n}\n';
  await fs.writeFile(path.join(root, 'entry/src/main/ets/features/settings/model/BuildVersions.ets'), output);
  return values;
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await syncBuildVersions();
