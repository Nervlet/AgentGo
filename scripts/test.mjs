import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawn } from 'node:child_process';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const suite = process.argv[2] ?? 'all';
const suites = ['all', 'client', 'native', 'remote', 'markdown', 'plugins', 'e2e'];
if (process.argv.length > 3 || !suites.includes(suite)) {
  console.error('Usage: node scripts/test.mjs [all|client|native|remote|markdown|plugins|e2e]');
  process.exit(1);
}
async function discover(directory) {
  const entries = await fs.readdir(path.join(root, directory), { withFileTypes: true });
  const files = await Promise.all(entries.map(entry => {
    const relative = path.join(directory, entry.name);
    if (entry.isDirectory()) return discover(relative);
    return /\.test\.(mjs|cjs)$/.test(entry.name) ? [relative] : [];
  }));
  return files.flat().sort();
}
const files = [];
// Native probes compile C++ and start local SSH servers; they run apart so CPU contention cannot fail the logic suite.
const native = (file) => file.endsWith('-native.test.mjs');
const clientFiles = (await discover('tests')).filter(file => !file.endsWith('remote-e2e.test.mjs'));
if (suite === 'all' || suite === 'client') files.push(...clientFiles.filter(file => !native(file)));
if (suite === 'all' || suite === 'native') files.push(...clientFiles.filter(native));
if (suite === 'all' || suite === 'client') files.push(...await discover('packages/mobile-agent/test'));
if (suite === 'all' || suite === 'remote') files.push(...await discover('packages/remote/tests'));
if (suite === 'all' || suite === 'markdown') files.push(...await discover('packages/chat-markdown/test'));
if (suite === 'all' || suite === 'plugins') {
  for (const entry of await fs.readdir(path.join(root, 'plugins/packages'), { withFileTypes: true })) {
    if (!entry.isDirectory()) continue;
    const directory = path.join('plugins/packages', entry.name, 'test');
    try { files.push(...await discover(directory)); }
    catch (error) { if (error.code !== 'ENOENT') throw error; }
  }
}
if (suite === 'all' || suite === 'e2e') files.push('tests/agent/remote-e2e.test.mjs');
const child = spawn(process.execPath, ['--test', ...files], { cwd: root, env: process.env, stdio: 'inherit' });
child.on('error', error => { console.error(error.message); process.exitCode = 1; });
child.on('exit', (code, signal) => { process.exitCode = signal ? 1 : code ?? 1; });
