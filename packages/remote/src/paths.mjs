import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { createHash } from 'node:crypto';
import { fail } from './errors.mjs';
import { OPENHARMONY_CACHE } from './environment.mjs';
export function runtimeArchiveSha256(marker = new URL('../../../.ready', import.meta.url)) {
  let digest;
  try { digest = fs.readFileSync(marker, 'utf8').trim(); }
  catch (error) { if (error.code === 'ENOENT') return undefined; throw error; }
  if (!/^[a-f0-9]{64}$/.test(digest)) fail('RUNTIME_IDENTITY', '远端组件构建信息无效');
  return digest;
}
export function privateDirectory(directory) {
  fs.mkdirSync(directory, { recursive: true, mode: 0o700 });
  const stat = fs.lstatSync(directory);
  if (!stat.isDirectory() || stat.isSymbolicLink() || (process.getuid && stat.uid !== process.getuid())) fail('UNSAFE_DATA_DIRECTORY', '远端数据目录权限不正确');
  fs.chmodSync(directory, 0o700);
  return fs.realpathSync(directory);
}
export function runtimePaths(dataDir) {
  const data = privateDirectory(path.resolve(dataDir));
  // macOS Unix sockets have a short path limit. A per-user directory prevents other users claiming the socket.
  const temp = process.platform === 'openharmony' ? OPENHARMONY_CACHE : os.tmpdir();
  const socketRoot = privateDirectory(path.join(temp, 'agentgo-' + (process.getuid?.() ?? 'user')));
  const key = createHash('sha256').update(data).digest('hex').slice(0, 20);
  return { data, socket: path.join(socketRoot, key + '.sock'), lock: path.join(socketRoot, key + '.lock') };
}
export function canonicalCwd(value) {
  if (value === '~') value = os.homedir();
  else if (value.startsWith('~/')) value = path.join(os.homedir(), value.slice(2));
  if (!path.isAbsolute(value)) fail('INVALID_DIRECTORY', '请选择远端绝对目录');
  try { const directory = fs.realpathSync(value); if (!fs.statSync(directory).isDirectory()) throw Error(); return directory; }
  catch { fail('INVALID_DIRECTORY', '远端目录不存在或无法访问'); }
}
export function durableAppend(file, record) {
  const fd = fs.openSync(file, fs.constants.O_WRONLY | fs.constants.O_CREAT | fs.constants.O_APPEND | fs.constants.O_NOFOLLOW, 0o600);
  try { fs.writeFileSync(fd, JSON.stringify(record) + '\n'); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
}
