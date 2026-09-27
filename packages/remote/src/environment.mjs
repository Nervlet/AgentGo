import os from 'node:os';
import path from 'node:path';

export function remoteEnvironment(name = 'stable', home = os.homedir()) {
  if (!['stable', 'dev'].includes(name)) throw new Error('Unknown AgentGo environment');
  const root = path.join(home, name === 'dev' ? '.agentgo-dev' : '.agentgo');
  return { name, root, dataDir: path.join(root, 'remote', 'data'), resourceHome: name === 'dev' ? root : home };
}

// Workers do not inherit model credentials, NODE_OPTIONS, provider overrides or CLI configuration.
export function workerEnvironment(source = process.env) {
  const result = {};
  for (const key of ['HOME', 'USER', 'LOGNAME', 'PATH', 'LANG', 'LC_ALL', 'TMPDIR', 'TZ']) {
    if (source[key]) result[key] = source[key];
  }
  result.PATH ||= '/usr/local/bin:/usr/bin:/bin';
  result.PI_OFFLINE = '1';
  result.NO_COLOR = '1';
  return result;
}
