import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { captureLocalAssetSources, recordLocalAssets, validateLocalAssets } from '../../scripts/local-assets.mjs';

async function fixture(t) {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), 'nervlet-local-assets-'));
  t.after(() => fs.rm(root, { recursive: true, force: true }));
  const files = [
    'scripts/local-assets.mjs', 'packages/web-terminal/package.json', 'packages/web-terminal/package-lock.json',
    'packages/web-terminal/vite.config.js', 'packages/web-terminal/index.html', 'packages/web-terminal/src/main.js',
    'packages/web-terminal/public/fonts/example.ttf', 'entry/src/main/resources/rawfile/terminal/index.html',
    'entry/src/main/resources/rawfile/terminal/assets/terminal.js',
    'entry/src/main/resources/rawfile/terminal/fonts/example.ttf',
    'packages/chat-markdown/package.json', 'packages/chat-markdown/package-lock.json', 'packages/chat-markdown/build.mjs',
    'packages/chat-markdown/src/index.js', 'entry/src/main/ets/vendor/chat-markdown/index.js',
    'entry/src/main/ets/vendor/chat-markdown/index.d.ts',
    'entry/src/main/ets/vendor/chat-markdown/markdown-it-LICENSE',
    'entry/src/main/ets/vendor/chat-markdown/highlight.js-LICENSE',
    'entry/src/main/resources/rawfile/licenses/chat-markdown.txt'
  ];
  for (const file of files) {
    await fs.mkdir(path.dirname(path.join(root, file)), { recursive: true });
    await fs.writeFile(path.join(root, file), `fixture: ${file}\n`);
  }
  for (const asset of ['terminal', 'markdown']) {
    await recordLocalAssets(asset, { root, sources: await captureLocalAssetSources(asset, { root }) });
  }
  return root;
}

test('manifests are deterministic across root locations and validate without node_modules', async t => {
  const first = await fixture(t), second = await fixture(t);
  assert.deepEqual(await validateLocalAssets({ root: first }), await validateLocalAssets({ root: second }));
  const initial = await fs.readFile(path.join(first, 'packages/web-terminal/assets-manifest.json'), 'utf8');
  await recordLocalAssets('terminal', { root: first, sources: await captureLocalAssetSources('terminal', { root: first }) });
  assert.equal(await fs.readFile(path.join(first, 'packages/web-terminal/assets-manifest.json'), 'utf8'), initial);
});

for (const [name, file] of [
  ['terminal source', 'packages/web-terminal/src/main.js'],
  ['terminal lockfile', 'packages/web-terminal/package-lock.json'],
  ['bundled font source', 'packages/web-terminal/public/fonts/example.ttf'],
  ['markdown source', 'packages/chat-markdown/src/index.js'],
  ['markdown build configuration', 'packages/chat-markdown/build.mjs'],
  ['shared fingerprint implementation', 'scripts/local-assets.mjs'],
  ['terminal output', 'entry/src/main/resources/rawfile/terminal/assets/terminal.js'],
  ['bundled font output', 'entry/src/main/resources/rawfile/terminal/fonts/example.ttf'],
  ['markdown output', 'entry/src/main/ets/vendor/chat-markdown/index.js'],
  ['third-party notices', 'entry/src/main/resources/rawfile/licenses/chat-markdown.txt']
]) {
  test(`${name} changes reject the existing manifest`, async t => {
    const root = await fixture(t);
    await fs.appendFile(path.join(root, file), 'changed');
    await assert.rejects(validateLocalAssets({ root }), /npm run build/);
  });
}

test('new and removed files are detected instead of checking only previously listed files', async t => {
  const root = await fixture(t);
  const added = path.join(root, 'packages/web-terminal/src/new-module.js');
  await fs.writeFile(added, 'new source');
  await assert.rejects(validateLocalAssets({ root }), /源码/);
  await fs.unlink(added);
  await fs.unlink(path.join(root, 'entry/src/main/resources/rawfile/terminal/fonts/example.ttf'));
  await assert.rejects(validateLocalAssets({ root }), /产物/);
});

test('absent manifests and invalid manifest versions require rebuilding', async t => {
  const root = await fixture(t);
  await fs.writeFile(path.join(root, 'packages/web-terminal/assets-manifest.json'), '{"version":99}');
  await assert.rejects(validateLocalAssets({ root }), /版本/);
  await fs.unlink(path.join(root, 'packages/web-terminal/assets-manifest.json'));
  await assert.rejects(validateLocalAssets({ root }), /npm run build/);
});

test('a source edit during a build cannot certify stale output', async t => {
  const root = await fixture(t);
  const sources = await captureLocalAssetSources('terminal', { root });
  await fs.appendFile(path.join(root, 'packages/web-terminal/src/main.js'), 'edited during build');
  await assert.rejects(recordLocalAssets('terminal', { root, sources }), /构建期间源码发生变化/);
  await assert.rejects(validateLocalAssets({ root }), /源码/);
});

test('recording refuses missing required bundles or license outputs', async t => {
  const root = await fixture(t);
  await fs.unlink(path.join(root, 'entry/src/main/ets/vendor/chat-markdown/highlight.js-LICENSE'));
  await assert.rejects(recordLocalAssets('markdown', {
    root, sources: await captureLocalAssetSources('markdown', { root })
  }), /ENOENT/);
  await fs.unlink(path.join(root, 'entry/src/main/resources/rawfile/terminal/assets/terminal.js'));
  await assert.rejects(recordLocalAssets('terminal', {
    root, sources: await captureLocalAssetSources('terminal', { root })
  }), /缺少终端 JavaScript bundle/);
});
