import fs from 'node:fs/promises';
import path from 'node:path';
import { createRequire } from 'node:module';
import { spawn } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { McpClient, StdioTransport } from '@earendil-works/pi-mcp';
import { PLUGIN_ROOT, approvedUrl, digest, releaseKey, releaseDigest } from './curated-catalog.mjs';
import { workerEnvironment } from './environment.mjs';

const require = createRequire(import.meta.url);
export async function atomicJson(file, value) {
  await fs.mkdir(path.dirname(file), { recursive: true, mode: 0o700 });
  const temporary = file + '.tmp-' + randomUUID();
  try { await fs.writeFile(temporary, JSON.stringify(value), { mode: 0o600, flag: 'wx' }); await fs.rename(temporary, file); }
  finally { await fs.rm(temporary, { force: true }); }
}
export function command(command, args, { cwd, env = {}, timeout = 15 * 60 * 1000, signal } = {}) {
  signal?.throwIfAborted();
  return new Promise((resolve, reject) => {
    const child = spawn(command, args, { cwd, env: { ...workerEnvironment(), ...env }, stdio: ['ignore', 'pipe', 'pipe'], detached: process.platform !== 'win32' });
    let output = '';
    const stop = () => { try { process.kill(-child.pid, 'SIGKILL'); } catch { child.kill('SIGKILL'); } };
    const timer = setTimeout(stop, timeout);
    signal?.addEventListener('abort', stop, { once: true });
    const cleanup = () => { clearTimeout(timer); signal?.removeEventListener('abort', stop); };
    for (const stream of [child.stdout, child.stderr]) stream?.on('data', bytes => { output = (output + bytes).slice(-4000); });
    child.once('error', error => { cleanup(); reject(error); });
    child.once('exit', code => { cleanup(); if (code === 0) resolve(output); else reject(Object.assign(Error(signal?.aborted ? 'PLUGIN_INSTALL_INTERRUPTED' : 'DEPENDENCY_INSTALL_FAILED'), { diagnostic: output })); });
  });
}
export async function download(url, destination, expected, fetchImpl, limit = 400 * 1024 * 1024, signal) {
  const response = await fetchImpl(url, { signal: AbortSignal.any([AbortSignal.timeout(10 * 60 * 1000), ...(signal ? [signal] : [])]) });
  if (!response.ok || !response.body) throw Error('PLUGIN_DOWNLOAD_FAILED');
  const file = await fs.open(destination, 'w', 0o600);
  let count = 0;
  const hash = (await import('node:crypto')).createHash('sha256');
  try {
    for await (const bytes of response.body) {
      signal?.throwIfAborted();
      count += bytes.length; if (count > limit) throw Error('PLUGIN_DOWNLOAD_TOO_LARGE');
      hash.update(bytes); await file.writeFile(bytes);
    }
  } finally { await file.close(); }
  if (hash.digest('hex') !== expected) throw Error('PLUGIN_INTEGRITY_FAILED');
}
function validateNpmLock(pkg, lock, entry) {
  if (pkg.dependencies?.['pi-web-access'] !== entry.upstreamVersion || lock.lockfileVersion !== 3 ||
      lock.packages?.['node_modules/pi-web-access']?.version !== entry.upstreamVersion) throw Error('PLUGIN_LOCK_INVALID');
  for (const [name, item] of Object.entries(lock.packages)) {
    if (!name) continue;
    if (!name.startsWith('node_modules/') || name.split('/').includes('..') || item.link ||
      !/^https:\/\/registry\.npmjs\.org\//.test(item.resolved ?? '') || !/^sha512-[A-Za-z0-9+/]+=*$/.test(item.integrity ?? '')) throw Error('PLUGIN_LOCK_INVALID');
  }
}
export async function installRelease(entry, directory, { fetchImpl = fetch, environment = {}, noSandbox = false, progress = () => {}, diagnosticStage = () => {}, signal } = {}) {
  signal?.throwIfAborted();
  const platform = process.platform + '-' + process.arch;
  if (!['darwin-arm64', 'linux-x64', 'linux-arm64'].includes(platform)) throw Error('PLUGIN_PLATFORM_UNSUPPORTED');
  // A repair must never remove the tree used by a running process. Publication
  // always creates a new tree; only the idle activation changes the active key.
  const release = path.join(directory, 'versions', releaseKey(entry) + '-' + randomUUID().slice(0, 8));
  const stage = release + '.staging-' + randomUUID();
  await fs.mkdir(stage, { recursive: true, mode: 0o700 });
  try {
    progress('downloading'); diagnosticStage('files');
    for (const [name, file] of Object.entries(entry.files)) {
      const target = path.join(stage, name);
      signal?.throwIfAborted();
      await fs.copyFile(path.join(PLUGIN_ROOT, 'packages', entry.id, name), target);
      const bytes = await fs.readFile(target);
      if (bytes.length !== file.size || digest(bytes) !== file.sha256) throw Error('PLUGIN_INTEGRITY_FAILED');
    }
    progress('installing'); diagnosticStage('dependencies');
    if (entry.id === 'web-access') {
      const pkg = JSON.parse(await fs.readFile(path.join(stage, 'package.json'), 'utf8'));
      const lock = JSON.parse(await fs.readFile(path.join(stage, 'package-lock.json'), 'utf8'));
      validateNpmLock(pkg, lock, entry);
      const npm = path.join(path.dirname(require.resolve('npm/package.json')), 'bin/npm-cli.js');
      await command(process.execPath, [npm, 'ci', '--omit=dev', '--ignore-scripts', '--legacy-peer-deps', '--no-audit', '--no-fund'],
        { cwd: stage, signal, env: { ...environment, ...(environment.HTTPS_PROXY ? { npm_config_https_proxy: environment.HTTPS_PROXY } : {}) } });
      progress('verifying'); diagnosticStage('verify');
      const client = new McpClient({ name: 'AgentGo plugin check', version: '1', requestTimeoutMs: 20000 });
      try {
        await client.connect(new StdioTransport({ command: process.execPath, args: [path.join(stage, 'node_modules/pi-web-access/dist/mcp-cli.js')], cwd: stage,
          inheritEnv: false, env: { ...workerEnvironment(), ...environment, PI_CODING_AGENT_DIR: stage } }));
        if (!(await client.listTools()).some(tool => tool.name === 'web_search')) throw Error('PLUGIN_TOOLS_MISSING');
      } finally { await client.close(); }
    } else {
      const target = entry.platforms[platform]; diagnosticStage('download-tools');
      await download(approvedUrl(target.uv.url, 'uv'), path.join(stage, 'uv.tar.gz'), target.uv.sha256, fetchImpl, 40 * 1024 * 1024, signal);
      diagnosticStage('extract-tools'); await fs.mkdir(path.join(stage, 'bin'));
      await command('tar', ['-xzf', path.join(stage, 'uv.tar.gz'), '--strip-components=1', '-C', path.join(stage, 'bin')], { signal });
      const uv = path.join(stage, 'bin/uv'); diagnosticStage('dependencies');
      await command(uv, ['sync', '--frozen', '--only-group', 'browser', '--python', '3.12', '--managed-python', '--no-build'],
        { cwd: stage, signal, env: { ...environment, UV_PYTHON_INSTALL_DIR: path.join(directory, 'python'), UV_CACHE_DIR: path.join(directory, 'cache'), UV_NO_PROGRESS: '1' } });
      diagnosticStage('download-browser');
      await download(approvedUrl(target.chrome.url, 'chrome'), path.join(stage, 'chrome.zip'), target.chrome.sha256, fetchImpl, 400 * 1024 * 1024, signal);
      diagnosticStage('extract-browser'); await fs.mkdir(path.join(stage, 'browser'));
      await command('unzip', ['-q', path.join(stage, 'chrome.zip'), '-d', path.join(stage, 'browser')], { signal });
      await fs.rm(path.join(stage, 'chrome.zip')); await fs.rm(path.join(stage, 'uv.tar.gz'));
      // Venv scripts contain their creation path. Use Python directly after publication.
      progress('verifying'); diagnosticStage('verify');
      const checkData = path.join(stage, 'check-profile');
      await command(path.join(stage, '.venv/bin/python'), [path.join(stage, 'server.py'), '--check'], { cwd: stage, timeout: 90000, signal,
        env: { ...environment, AGENTGO_BROWSER_DATA: checkData, AGENTGO_BROWSER_EXECUTABLE: path.join(stage, 'browser', target.chrome.executable), AGENTGO_BROWSER_NO_SANDBOX: noSandbox ? '1' : '0' } });
      await fs.rm(checkData, { recursive: true, force: true });
    }
    signal?.throwIfAborted(); await fs.writeFile(path.join(stage, '.ready'), releaseDigest(entry), { mode: 0o600 });
    await fs.rename(stage, release);
    return release;
  } finally { await fs.rm(stage, { recursive: true, force: true }); }
}
