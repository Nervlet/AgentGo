import test from 'node:test';
import assert from 'node:assert/strict';
import { BrowserWorker } from './browser-worker.mjs';
import { runInNewContext } from 'node:vm';
import { build } from 'esbuild';
import { src } from '../browser-build.mjs';

// Match the shipped ES2022 target, including the WASM binary decoder.
const hostBundle = await build({ entryPoints: [src('codemode-browser.mjs')], bundle: true, platform: 'browser', format: 'cjs', target: 'es2022', loader: { '.wasm': 'binary' }, write: false });
function loadHost(overrides = {}) {
  const module = { exports: {} };
  runInNewContext(hostBundle.outputFiles[0].text, { module, Uint8Array, ArrayBuffer, WebAssembly, atob, Worker: BrowserWorker, URL, location: { href: 'https://app.test/mobile-agent/index.html' }, setTimeout, clearTimeout, AbortController, performance, ...overrides });
  return module.exports.CodemodeSandbox;
}
const CodemodeSandbox = loadHost();

test('browser QuickJS bundle discovers and runs parallel tools with data-only store and no host access', { timeout: 10000 }, async t => {
  let active = 0, peak = 0;
  const sandbox = new CodemodeSandbox({ timeoutMs: 4000, memoryLimitBytes: 32 * 1024 * 1024,
    tools: [{ name: 'read_value', description: 'Read', async execute(args) { peak = Math.max(peak, ++active); await new Promise(r => setTimeout(r, 20)); active--; return args.value; } }],
    globals: [{ name: 'tool_search', execute: async () => 'tools.read_value({value:number})' }] });
  t.after(() => sandbox.close());
  const result = await sandbox.execute('text(await tool_search({query:"read"})); text(await Promise.all([tools.read_value({value:1}),tools.read_value({value:2})])); store("x", {n:3}); text([typeof fetch,typeof process,typeof require]);');
  assert.equal(result.ok, true, JSON.stringify(result)); assert.equal(peak, 2);
  assert.equal(result.calls.length, 2); assert.equal(result.storeWrites.set.x.n, 3);
  assert.match(JSON.stringify(result.output), /undefined/);
  const restored = await sandbox.execute('text(load("x")); store("x", undefined)', { store: { x: 7 } });
  assert.equal(restored.ok, true); assert.equal(restored.storeWrites.delete[0], 'x');
});
test('browser worker terminates loops and excessive output, then remains usable', { timeout: 10000 }, async t => {
  const sandbox = new CodemodeSandbox({ timeoutMs: 1000, memoryLimitBytes: 32 * 1024 * 1024, tools: [], globals: [] });
  t.after(() => sandbox.close());
  assert.equal((await sandbox.execute('while(true) {}')).error.kind, 'timeout');
  const abort = new AbortController(); const pending = sandbox.execute('while(true) {}', { signal: abort.signal });
  setTimeout(() => abort.abort(), 50); assert.equal((await pending).error.kind, 'aborted');
  assert.equal((await sandbox.execute('text("x".repeat(140000))')).ok, false);
  assert.equal((await sandbox.execute('store("x", "x".repeat(140000))')).ok, false);
  assert.equal((await sandbox.execute('throw new Error("fixture")')).ok, false);
  assert.equal((await sandbox.execute('text(42)')).ok, true);
});

test('failed WASM compilation reports its cause and permits a later execution', async t => {
  let attempts = 0;
  const Host = loadHost({ WebAssembly: { compile(bytes) {
    if (++attempts === 1) return Promise.reject(new Error('compile fixture'));
    return WebAssembly.compile(bytes);
  } } });
  const sandbox = new Host({ timeoutMs: 4000, memoryLimitBytes: 32 * 1024 * 1024, tools: [], globals: [] });
  t.after(() => sandbox.close());
  assert.match((await sandbox.execute('text(1)')).error.message, /Compiling QuickJS WASM failed: compile fixture/);
  assert.equal((await sandbox.execute('text(2)')).ok, true);
  assert.equal(attempts, 2);
});

test('worker creation and initialization failures identify the failing stage and release the worker', async () => {
  let terminated = 0;
  for (const [Worker, expected] of [
    [class { constructor() { throw new Error('origin fixture'); } }, /Creating script Worker failed: origin fixture/],
    [class { postMessage() { throw new Error('clone fixture'); } terminate() { terminated++; } }, /Initializing script Worker failed: clone fixture/]
  ]) {
    const Host = loadHost({ Worker });
    const sandbox = new Host({ timeoutMs: 4000, tools: [], globals: [] });
    const result = await sandbox.execute('text(1)');
    assert.equal(result.ok, false);
    assert.match(result.error.message, expected);
    assert.equal(sandbox.active.size, 0);
  }
  assert.equal(terminated, 1);
});
