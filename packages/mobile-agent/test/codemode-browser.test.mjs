import test from 'node:test';
import assert from 'node:assert/strict';
import { Worker } from 'node:worker_threads';
import { runInNewContext } from 'node:vm';
import { build } from 'esbuild';
import { codemodePlugin, src } from '../browser-build.mjs';

// Run the actual browser bundles through the Web Worker message interface.
const workerBundle = await build({ entryPoints: [src('codemode-worker.mjs')], bundle: true, platform: 'browser', format: 'iife', target: 'es2022', plugins: [codemodePlugin], write: false });
const hostBundle = await build({ entryPoints: [src('codemode-browser.mjs')], bundle: true, platform: 'browser', format: 'cjs', loader: { '.wasm': 'binary' }, write: false });
class BrowserWorker {
  constructor(url) {
    assert.equal(url.href, 'https://app.test/mobile-agent/codemode-worker.js');
    this.worker = new Worker(`const {parentPort}=require('node:worker_threads'); globalThis.postMessage=data=>parentPort.postMessage(data); parentPort.on('message',data=>globalThis.onmessage({data}));\n${workerBundle.outputFiles[0].text}`, { eval: true });
    this.worker.on('message', data => this.onmessage?.({ data }));
    this.worker.on('error', error => this.onerror?.(error));
  }
  postMessage(value) { this.worker.postMessage(value); }
  terminate() { void this.worker.terminate(); }
}
const module = { exports: {} };
runInNewContext(hostBundle.outputFiles[0].text, { module, Uint8Array, ArrayBuffer, WebAssembly, atob, Worker: BrowserWorker, URL, location: { href: 'https://app.test/mobile-agent/index.html' }, setTimeout, clearTimeout, AbortController, performance });
const { CodemodeSandbox } = module.exports;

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
