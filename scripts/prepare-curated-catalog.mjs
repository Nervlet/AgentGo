import fs from 'node:fs/promises';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { validateCatalog } from '../packages/remote/src/curated-catalog.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export async function prepareCuratedCatalog() {
  const browser = JSON.parse(await fs.readFile(path.join(root, 'plugins/browser-assets.json'), 'utf8'));
  const definitions = [
    { id: 'web-access', name: 'Web Access', upstream: 'https://github.com/nicobailon/pi-web-access', dependency: 'pi-web-access' },
    { id: 'agent-browser', name: 'Browser', upstream: 'https://github.com/vercel-labs/agent-browser', dependency: 'agent-browser' }
  ];
  const plugins = [];
  for (const definition of definitions) {
    const files = {};
    const directory = path.join(root, 'plugins/packages', definition.id);
    const {dependency,...metadata} = definition;
    const upstreamVersion = JSON.parse(await fs.readFile(path.join(directory, 'package.json'), 'utf8')).dependencies[dependency];
    for (const name of ['package.json','package-lock.json']) {
      const bytes = await fs.readFile(path.join(directory, name));
      files[name] = { sha256: createHash('sha256').update(bytes).digest('hex'), size: bytes.length };
    }
    plugins.push({ ...metadata, upstreamVersion, files,
      ...(definition.id === 'agent-browser' ? { platforms: browser } : {}) });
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
