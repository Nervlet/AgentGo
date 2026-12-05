import { build } from 'esbuild';
import fs from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { captureLocalAssetSources, recordLocalAssets } from '../../scripts/local-assets.mjs';
const buildSources = await captureLocalAssetSources('markdown');
const output = new URL('../../entry/src/main/ets/vendor/chat-markdown/', import.meta.url);
await fs.mkdir(output, { recursive: true });
await build({ entryPoints: [fileURLToPath(new URL('./src/index.js', import.meta.url))],
  outfile: fileURLToPath(new URL('index.js', output)), bundle: true, format: 'esm',
  platform: 'browser', target: 'es2020', minify: true, legalComments: 'eof' });
await fs.copyFile(new URL('./src/index.d.ts', import.meta.url), new URL('index.d.ts', output));
for (const [name, file] of [['markdown-it', 'LICENSE'], ['highlight.js', 'LICENSE']]) {
  await fs.copyFile(new URL('./node_modules/' + name + '/' + file, import.meta.url), new URL(name + '-LICENSE', output));
}
const lock = JSON.parse(await fs.readFile(new URL('./package-lock.json', import.meta.url), 'utf8'));
const notices = [];
for (const [directory, info] of Object.entries(lock.packages)) {
  if (!directory || info.dev) continue;
  const files = await fs.readdir(new URL('./' + directory + '/', import.meta.url));
  const license = files.find(file => /^licen[sc]e(?:[.-]|$)/i.test(file));
  if (!license) throw Error('Missing license: ' + directory);
  notices.push(directory.replace('node_modules/', '') + ' ' + info.version + '\n\n' +
    await fs.readFile(new URL('./' + directory + '/' + license, import.meta.url), 'utf8'));
}
await fs.writeFile(new URL('../../entry/src/main/resources/rawfile/licenses/chat-markdown.txt', import.meta.url),
  notices.join('\n\n---\n\n').replace(/[ \t]+(?=\r?$)/gm, ''));
await recordLocalAssets('markdown', { sources: buildSources });
