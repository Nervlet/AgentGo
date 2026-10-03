import assert from 'node:assert/strict';
import { Worker } from 'node:worker_threads';
import { build } from 'esbuild';
import { codemodePlugin, src } from '../browser-build.mjs';

// Exercise the shipped QuickJS worker through the browser message interface.
const bundle = await build({ entryPoints: [src('codemode-worker.mjs')], bundle: true, platform: 'browser', format: 'iife', target: 'es2022', plugins: [codemodePlugin], write: false });
export class BrowserWorker {
  constructor(url) {
    assert.equal(url.href, 'https://app.test/mobile-agent/codemode-worker.js');
    this.worker = new Worker(`const {parentPort}=require('node:worker_threads'); globalThis.postMessage=data=>parentPort.postMessage(data); parentPort.on('message',data=>globalThis.onmessage({data}));\n${bundle.outputFiles[0].text}`, { eval: true });
    this.worker.on('message', data => this.onmessage?.({ data }));
    this.worker.on('error', error => this.onerror?.(error));
  }
  postMessage(value) { this.worker.postMessage(value); }
  terminate() { void this.worker.terminate(); }
}
