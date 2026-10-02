import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export function resolveToolchain(env = process.env) {
  const candidates = [env.DEVECO_CLI_CLT_PATH, env.DEVECO_STUDIO_HOME, env.DEVECO_CLI_STUDIO_PATH,
    env.DEVECO_HOME, path.join(os.homedir(), 'Library/Caches/AgentGo/toolchains/26.0.0.851/command-line-tools'),
    '/Applications/DevEco-Studio.app/Contents',
    path.join(os.homedir(), 'Applications/DevEco-Studio.app/Contents')].filter(Boolean);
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
