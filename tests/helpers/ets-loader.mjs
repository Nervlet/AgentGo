import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { runInNewContext } from 'node:vm';
const require = createRequire(import.meta.url);
const candidates = [process.env.NERVLET_TYPESCRIPT,
  fileURLToPath(new URL('../../node_modules/typescript/lib/typescript.js', import.meta.url)),
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js'
].filter(Boolean);
const compiler = candidates.find(existsSync);
if (!compiler) throw new Error('Set NERVLET_TYPESCRIPT to typescript/lib/typescript.js');
const ts = require(compiler);
export function loadEts(relative, dependencies = {}, globals = {}) {
  const source = readFileSync(new URL('../../' + relative, import.meta.url), 'utf8');
  const code = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText;
  const result = { exports: {} };
  runInNewContext(code, { ...globals, exports: result.exports, require(name) {
    if (!(name in dependencies)) throw new Error('Unexpected dependency: ' + name);
    return dependencies[name];
  } });
  return result.exports;
}
