import fs from 'node:fs/promises';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { validateCatalog } from '../packages/remote/src/curated-catalog.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export async function prepareCuratedCatalog() {
  const browser = JSON.parse(await fs.readFile(path.join(root, 'plugins/browser-assets.json'), 'utf8'));
  const definitions = [
    { id: 'web-access', name: 'Web Access', upstream: 'https://github.com/nicobailon/pi-web-access', files: ['package.json', 'package-lock.json'] },
    { id: 'browser-use', name: 'Browser Use', upstream: 'https://github.com/browser-use/browser-use', files: ['pyproject.toml', 'uv.lock', 'server.py'] }
  ];
  const plugins = [];
  for (const definition of definitions) {
    const files = {};
    const directory = path.join(root, 'plugins/packages', definition.id);
    const upstreamVersion = definition.id === 'web-access' ? JSON.parse(await fs.readFile(path.join(directory, 'package.json'), 'utf8')).dependencies['pi-web-access'] :
      (await fs.readFile(path.join(directory, 'uv.lock'), 'utf8')).match(/\[\[package\]\]\nname = "browser-use"\nversion = "([^"]+)"/)?.[1];
    for (const name of definition.files) {
      const bytes = await fs.readFile(path.join(directory, name));
      files[name] = { sha256: createHash('sha256').update(bytes).digest('hex'), size: bytes.length };
    }
    plugins.push({ ...definition, upstreamVersion, files,
      ...(definition.id === 'browser-use' ? { platforms: browser } : {}) });
  }
  const catalog = validateCatalog({ format: 1, adapter: 1, plugins });
  const file = path.join(root, 'plugins/catalog.json'), content = JSON.stringify(catalog, null, 2) + '\n';
  if (await fs.readFile(file, 'utf8').catch(error => { if (error.code !== 'ENOENT') throw error; return ''; }) !== content) await fs.writeFile(file, content);
  return catalog;
}
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const catalog = await prepareCuratedCatalog();
  console.log('Prepared bundled plugins: ' + catalog.plugins.map(p => p.id).join(', '));
}
