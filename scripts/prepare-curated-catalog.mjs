import fs from 'node:fs/promises';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export async function prepareCuratedCatalog() {
  const browser = JSON.parse(await fs.readFile(path.join(root, 'plugins/browser-assets.json'), 'utf8'));
  const definitions = [
    { id: 'web-access', name: 'Web Access', upstream: 'https://github.com/nicobailon/pi-web-access', upstreamVersion: '0.36.0', files: ['package.json', 'package-lock.json'] },
    { id: 'browser-use', name: 'Browser Use', upstream: 'https://github.com/browser-use/browser-use', upstreamVersion: '0.13.10', files: ['package.json', 'pyproject.toml', 'uv.lock', 'server.py'] }
  ];
  const plugins = [];
  for (const definition of definitions) {
    const files = {};
    const directory = path.join(root, 'plugins/packages', definition.id);
    const pkg = JSON.parse(await fs.readFile(path.join(directory, 'package.json'), 'utf8'));
    for (const name of definition.files) {
      const bytes = await fs.readFile(path.join(directory, name));
      files[name] = { sha256: createHash('sha256').update(bytes).digest('hex'), size: bytes.length };
    }
    plugins.push({ ...definition, version: pkg.version, adapter: 1, minRuntime: '0.1.29', files,
      releaseNotes: definition.id === 'web-access' ? '搜索、网页提取与结果分页；使用上游标准 MCP。' : '关闭自动下载浏览器扩展，保持固定依赖；本地无头浏览器与会话 profile 使用上游标准 MCP。',
      ...(definition.id === 'browser-use' ? { platforms: browser } : {}) });
  }
  const catalog = { format: 1, adapter: 1, plugins };
  await fs.writeFile(path.join(root, 'plugins/catalog.json'), JSON.stringify(catalog, null, 2) + '\n');
  return catalog;
}
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const catalog = await prepareCuratedCatalog();
  console.log('Prepared curated catalog: ' + catalog.plugins.map(p => p.id + '@' + p.version).join(', '));
}
