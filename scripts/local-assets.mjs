import { createHash } from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const defaultRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const manifestVersion = 1;
const definitions = {
  terminal: {
    directory: 'packages/web-terminal',
    sources: ['scripts/local-assets.mjs', 'packages/web-terminal/package.json', 'packages/web-terminal/package-lock.json',
      'packages/web-terminal/vite.config.js', 'packages/web-terminal/index.html', 'packages/web-terminal/src', 'packages/web-terminal/public'],
    outputs: ['entry/src/main/resources/rawfile/terminal'],
    requiredOutputs: ['entry/src/main/resources/rawfile/terminal/index.html'],
    bundleDirectory: 'entry/src/main/resources/rawfile/terminal/assets'
  },
  markdown: {
    directory: 'packages/chat-markdown',
    sources: ['scripts/local-assets.mjs', 'packages/chat-markdown/package.json', 'packages/chat-markdown/package-lock.json',
      'packages/chat-markdown/build.mjs', 'packages/chat-markdown/src'],
    outputs: ['entry/src/main/ets/vendor/chat-markdown', 'entry/src/main/resources/rawfile/licenses/chat-markdown.txt'],
    requiredOutputs: ['entry/src/main/ets/vendor/chat-markdown/index.js',
      'entry/src/main/ets/vendor/chat-markdown/index.d.ts',
      'entry/src/main/ets/vendor/chat-markdown/markdown-it-LICENSE',
      'entry/src/main/ets/vendor/chat-markdown/highlight.js-LICENSE',
      'entry/src/main/resources/rawfile/licenses/chat-markdown.txt']
  }
};

function definition(asset) {
  const value = definitions[asset];
  if (!Object.hasOwn(definitions, asset)) throw new Error(`Unknown local asset: ${asset}`);
  return value;
}

function rebuildError(asset, reason) {
  return new Error(`本地 ${asset} 产物校验失败：${reason}。请在 ${definition(asset).directory}/ 运行 npm run build 后重试。`);
}

async function digest(root, roots) {
  const files = [];
  async function visit(relative) {
    const absolute = path.join(root, relative);
    const stat = await fs.lstat(absolute);
    if (stat.isSymbolicLink()) throw new Error(`不支持构建输入或产物符号链接：${relative}`);
    if (stat.isDirectory()) {
      const entries = (await fs.readdir(absolute)).filter(name => name !== '.DS_Store').sort();
      for (const name of entries) await visit(`${relative}/${name}`);
    } else if (stat.isFile()) {
      files.push([relative, createHash('sha256').update(await fs.readFile(absolute)).digest('hex')]);
    } else {
      throw new Error(`不支持的构建文件：${relative}`);
    }
  }
  for (const relative of [...roots].sort()) await visit(relative);
  files.sort((left, right) => left[0] < right[0] ? -1 : left[0] > right[0] ? 1 : 0);
  return { sha256: createHash('sha256').update(JSON.stringify(files)).digest('hex'), files: files.length };
}

function sameDigest(left, right) {
  return left?.sha256 === right.sha256 && left?.files === right.files;
}

async function outputDigest(asset, root) {
  const config = definition(asset);
  for (const relative of config.requiredOutputs) {
    const stat = await fs.lstat(path.join(root, relative));
    if (!stat.isFile() || stat.size === 0) throw new Error(`缺少有效产物：${relative}`);
  }
  if (config.bundleDirectory) {
    const bundles = await fs.readdir(path.join(root, config.bundleDirectory));
    if (!bundles.some(name => name.endsWith('.js'))) throw new Error('缺少终端 JavaScript bundle');
  }
  return digest(root, config.outputs);
}

// Capture before building so edits made during a build cannot certify an older bundle.
export async function captureLocalAssetSources(asset, { root = defaultRoot } = {}) {
  return digest(root, definition(asset).sources);
}

export async function recordLocalAssets(asset, { root = defaultRoot, sources } = {}) {
  const currentSources = await captureLocalAssetSources(asset, { root });
  if (!sources || !sameDigest(sources, currentSources)) {
    throw rebuildError(asset, '构建期间源码发生变化或缺少构建开始时的摘要');
  }
  const manifest = { version: manifestVersion, asset, sources: currentSources,
    outputs: await outputDigest(asset, root) };
  const target = path.join(root, definition(asset).directory, 'assets-manifest.json');
  await fs.writeFile(target, JSON.stringify(manifest, null, 2) + '\n');
  return manifest;
}

// Read-only and offline: normal HAP builds use the checked-in bundles without npm install/build.
export async function validateLocalAssets({ root = defaultRoot, assets = Object.keys(definitions) } = {}) {
  const manifests = [];
  for (const asset of assets) {
    const config = definition(asset);
    let manifest;
    try {
      manifest = JSON.parse(await fs.readFile(path.join(root, config.directory, 'assets-manifest.json'), 'utf8'));
      if (manifest.version !== manifestVersion || manifest.asset !== asset) throw new Error('摘要版本或类型无效');
      if (!sameDigest(manifest.sources, await captureLocalAssetSources(asset, { root }))) {
        throw new Error('源码或构建依赖清单发生变化');
      }
      if (!sameDigest(manifest.outputs, await outputDigest(asset, root))) {
        throw new Error('生成产物发生变化或不完整');
      }
    } catch (error) {
      throw rebuildError(asset, error.message);
    }
    manifests.push(manifest);
  }
  return manifests;
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const [command, ...assets] = process.argv.slice(2);
  if (command !== '--check') {
    console.error('Usage: node scripts/local-assets.mjs --check [terminal markdown]');
    process.exitCode = 1;
  } else {
    try {
      const results = await validateLocalAssets(assets.length ? { assets } : {});
      console.log(`本地 UI 产物校验通过：${results.map(result => result.asset).join(', ')}`);
    } catch (error) {
      console.error(error.message);
      process.exitCode = 1;
    }
  }
}
