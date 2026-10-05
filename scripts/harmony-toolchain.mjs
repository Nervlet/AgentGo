import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const TOOLCHAIN_CACHE = ['Library', 'Caches', 'AgentGo', 'toolchains'];
function compareVersions(left, right) {
  const a = left.split('.').map(Number), b = right.split('.').map(Number);
  for (let index = 0; index < Math.max(a.length, b.length); index++) {
    const difference = (a[index] ?? 0) - (b[index] ?? 0);
    if (difference) return difference;
  }
  return 0;
}
/** Extracted Command Line Tools versions under the AgentGo cache, newest first. */
function cachedToolchains(home) {
  const root = path.join(home, ...TOOLCHAIN_CACHE);
  return fs.readdirSync(root)
    .filter(name => /^\d+(?:\.\d+)*$/.test(name))
    .filter(name => { try { return fs.statSync(path.join(root, name)).isDirectory(); } catch (_) { return false; } })
    .sort((left, right) => compareVersions(right, left))
    .map(name => path.join(root, name, 'command-line-tools'));
}
export function resolveToolchain(env = process.env, home = os.homedir()) {
  let cached = [];
  try { cached = cachedToolchains(home); } catch (_) { cached = []; }
  const candidates = [env.DEVECO_CLI_CLT_PATH, env.DEVECO_STUDIO_HOME, env.DEVECO_CLI_STUDIO_PATH,
    env.DEVECO_HOME, ...cached,
    '/Applications/DevEco-Studio.app/Contents',
    path.join(home, 'Applications/DevEco-Studio.app/Contents')].filter(Boolean);
  for (const candidate of candidates) {
    for (const base of [candidate, path.join(candidate, 'Contents')]) {
      for (const tools of [path.join(base, 'tools'), base]) {
        const node = [path.join(tools, 'node/bin/node'), path.join(tools, 'tool/node/bin/node')].find(fs.existsSync);
        const hvigor = path.join(tools, 'hvigor/bin/hvigorw.js');
        if (!node || !fs.existsSync(hvigor)) continue;
        const sdk = env.DEVECO_SDK_HOME || path.join(base, 'sdk');
        const javaHome = env.JAVA_HOME || [path.join(base, 'jbr/Contents/Home'),
          '/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home'].find(fs.existsSync);
        return { node, hvigor, sdk, javaHome, env: { ...env,
          NODE_HOME: path.dirname(path.dirname(node)), DEVECO_SDK_HOME: sdk,
          OHOS_NDK_HOME: env.OHOS_NDK_HOME || path.join(sdk, 'default/openharmony/native'),
          ...(javaHome && fs.existsSync(javaHome) ? { JAVA_HOME: javaHome } : {}),
          PATH: `${path.dirname(node)}:${path.join(tools, 'ohpm/bin')}:${env.PATH || ''}` } };
      }
    }
  }
  throw new Error('未找到 HarmonyOS 工具链。请设置 DEVECO_CLI_CLT_PATH（命令行工具根目录）或 DEVECO_STUDIO_HOME。');
}
