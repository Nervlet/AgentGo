import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export function parseRuntimeVersion(value) {
  if (typeof value !== 'string' || !/^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.test(value)) return null;
  const parts = value.split('.').map(Number);
  return parts.every(Number.isSafeInteger) ? parts : null;
}
export function compareRuntimeVersions(left, right) {
  const a = parseRuntimeVersion(left), b = parseRuntimeVersion(right);
  if (!a || !b) throw new Error('Invalid runtime release version.');
  for (let i = 0; i < 3; i++) if (a[i] !== b[i]) return a[i] < b[i] ? -1 : 1;
  return 0;
}

/** A stopped service must not be bootstrapped at an older installed release by an older App. */
export function newestInstalledRuntime(cliUrl, version) {
  const cli = fileURLToPath(cliUrl);
  const current = path.resolve(path.dirname(cli), '../../..');
  const versions = path.dirname(current);
  const fallback = { node: process.execPath, cli, version };
  if (path.basename(versions) !== 'versions') return fallback;
  const ownName = path.basename(current);
  const platform = /-(darwin-arm64|linux-x64|linux-arm64|openharmony-arm64)-[a-f0-9]{12}$/.exec(ownName)?.[1];
  if (!platform) return fallback;
  let best = fallback;
  const hashes = new Map(), conflicts = new Set();
  for (const name of fs.readdirSync(versions)) {
    const match = new RegExp('^(\\d+\\.\\d+\\.\\d+)-' + platform + '-([a-f0-9]{12})$').exec(name);
    if (!match || !parseRuntimeVersion(match[1]) || compareRuntimeVersions(match[1], version) < 0) continue;
    const directory = path.join(versions, name);
    let ready;
    try {
      if (!fs.lstatSync(directory).isDirectory() || fs.lstatSync(directory).isSymbolicLink()) continue;
      ready = fs.readFileSync(path.join(directory, '.ready'), 'utf8').trim();
      if (!/^[a-f0-9]{64}$/.test(ready) || !ready.startsWith(match[2])) continue;
    } catch { continue; /* Ignore unpublished stages, never remove another installer's files. */ }
    if (hashes.has(match[1]) && hashes.get(match[1]) !== ready) conflicts.add(match[1]);
    hashes.set(match[1], ready);
    if (compareRuntimeVersions(match[1], best.version) > 0)
      best = { node: platform === 'openharmony-arm64' ? process.execPath : path.join(directory, 'bin/node'),
        cli: path.join(directory, 'packages/remote/src/cli.mjs'), version: match[1] };
  }
  if (conflicts.has(best.version)) throw new Error('Conflicting runtime builds share the same release version. Install a newer runtime release.');
  if (best !== fallback && (!fs.lstatSync(best.node).isFile() || !fs.lstatSync(best.cli).isFile()))
    throw new Error('The newest installed runtime is damaged. Repair it instead of starting an older release.');
  return best;
}
