import { build } from 'esbuild';
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { syncApplicationCapabilities } from '../../scripts/sync-application-capabilities.mjs';
await syncApplicationCapabilities({ check: true });
const out = fileURLToPath(new URL('../../entry/src/main/resources/rawfile/mobile-agent/', import.meta.url));
await fs.mkdir(out, { recursive: true });
import { codemodePlugin, src } from './browser-build.mjs';
const worker = await build({ metafile: true, entryPoints: [src('codemode-worker.mjs')], bundle: true, platform: 'browser', format: 'iife', target: 'es2022', minify: true, plugins: [codemodePlugin], outfile: out + 'codemode-worker.js', legalComments: 'eof' });
const bundled = await build({ plugins: [codemodePlugin], loader: { '.wasm': 'binary' }, metafile: true, entryPoints: [fileURLToPath(new URL('src/index.mjs', import.meta.url))], bundle: true, platform: 'browser', format: 'iife', target: 'es2022', minify: true, outfile: out + 'agent.js', legalComments: 'eof' });
await fs.writeFile(out + 'index.html', "<!doctype html><html><head><meta charset=\"utf-8\"><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; worker-src 'self'; connect-src 'none'; base-uri 'none'; form-action 'none'\"></head><body><script src=\"agent.js\"></script></body></html>");
console.log('手机 Pi 核心已打包');

const { builtinModels } = await import('@earendil-works/pi-ai/providers/all');
const models = builtinModels(); const origins = {};
for (const provider of models.getProviders()) origins[provider.id] = [...new Set(models.getModels(provider.id).map(m => { try { return new URL(m.baseUrl).origin; } catch { return ''; } }).filter(Boolean))];
await fs.writeFile(fileURLToPath(new URL('../../entry/src/main/ets/core/agent/local/LocalModelOrigins.ets', import.meta.url)), '// Generated from the pinned mobile Pi catalog.\nexport const LOCAL_MODEL_ORIGINS: Record<string, string[]> = ' + JSON.stringify(origins, null, 2) + ';\n');

const packageRoots = new Set();
const emittedInputs = Object.values({ ...bundled.metafile.outputs, ...worker.metafile.outputs }).flatMap(output => Object.entries(output.inputs).filter(([, value]) => value.bytesInOutput > 0).map(([file]) => file));
for (const file of emittedInputs) {
  const absolute = path.resolve(file); const index = absolute.lastIndexOf('/node_modules/');
  if (index < 0) continue;
  const parts = absolute.slice(index + 14).split('/'); const name = parts[0].startsWith('@') ? parts.slice(0, 2).join('/') : parts[0];
  packageRoots.add(absolute.slice(0, index + 14) + name);
}
const notices = [];
for (const directory of [...packageRoots].sort()) {
  const pkg = JSON.parse(await fs.readFile(path.join(directory, 'package.json'), 'utf8'));
  const files = (await fs.readdir(directory)).filter(name => /^(licen[cs]e|copying)([.-]|$)/i.test(name));
  let license = '';
  for (const file of files) if ((await fs.stat(path.join(directory, file))).isFile()) license += await fs.readFile(path.join(directory, file), 'utf8') + '\n';
  if (!license && pkg.name.startsWith('@earendil-works/') && pkg.license === 'MIT') license = await fs.readFile(new URL('licenses/pi-MIT.txt', import.meta.url), 'utf8');
  // Upstream npm tarballs omit these licenses; retain the exact upstream texts.
  // https://github.com/standard-webhooks/standard-webhooks/blob/main/libraries/LICENSE
  if (!license && pkg.name === 'standardwebhooks' && pkg.license === 'MIT') license = await fs.readFile(new URL('licenses/standardwebhooks-MIT.txt', import.meta.url), 'utf8');
  if (!license) throw new Error('Missing license for bundled mobile dependency: ' + pkg.name);
  notices.push(pkg.name + '@' + pkg.version + ' (' + pkg.license + ')\n' + license);
}
await fs.writeFile(out + 'THIRD_PARTY_LICENSES.txt', notices.join('\n\n--------------------\n\n'));
