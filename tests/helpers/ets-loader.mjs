import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { runInNewContext } from 'node:vm';
import assert from 'node:assert/strict';
const require = createRequire(import.meta.url);
const candidates = [process.env.NERVLET_TYPESCRIPT,
  fileURLToPath(new URL('../../node_modules/typescript/lib/typescript.js', import.meta.url)),
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js'
].filter(Boolean);
const compiler = candidates.find(existsSync);
if (!compiler) throw new Error('Set NERVLET_TYPESCRIPT to typescript/lib/typescript.js');
const ts = require(compiler);
export function compileEts(source, fileName = 'module.ts') {
  const result = ts.transpileModule(source, { fileName, reportDiagnostics: true,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } });
  assert.deepEqual(result.diagnostics.filter(item => item.category === ts.DiagnosticCategory.Error), [], fileName);
  return result.outputText;
}
export function loadEts(relative, dependencies = {}, globals = {}) {
  const source = readFileSync(new URL('../../' + relative, import.meta.url), 'utf8');
  const code = compileEts(source, relative.replace(/\.ets$/, '.ts'));
  const result = { exports: {} };
  runInNewContext(code, { ...globals, exports: result.exports, require(name) {
    if (!(name in dependencies)) throw new Error('Unexpected dependency: ' + name);
    return dependencies[name];
  } });
  return result.exports;
}
