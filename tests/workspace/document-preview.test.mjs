import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { runEts, loadEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';

const bundle = readFileSync(new URL('../../entry/src/main/ets/vendor/chat-markdown/index.js', import.meta.url));
const { renderWorkspaceMarkdown } = await import('data:text/javascript;base64,' + bundle.toString('base64'));
const src = readFileSync(new URL('../../entry/src/main/ets/features/workspace/components/WorkspaceDocumentPreview.ets', import.meta.url), 'utf8');
const code = compileArkUIController(src, 'WorkspaceDocumentPreview');
const bitmap = Uint8Array.from([137,80,78,71,13,10,26,10,0,1]);
const request = (address, { main = true, gesture = false, redirect = false, method = 'GET' } = {}) => ({
  getRequestUrl: () => address, isMainFrame: () => main, isRequestGesture: () => gesture, isRedirect: () => redirect, getRequestMethod: () => method
});

function harness() {
  const external = [], files = [], images = [];
  class WebResourceResponse {
    constructor() { this.done = new Promise(resolve => { this.finish = resolve; }); }
    setResponseData(data) { this.data = data; }
    setResponseMimeType(mime) { this.mime = mime; }
    setResponseCode(code) { this.code = code; }
    setResponseHeader() {}
    setResponseEncoding() {}
    setReasonMessage() {}
    setResponseIsReady(ready) { if (ready) this.finish(this); }
  }
  const dependencies = {
    '@kit.ArkWeb': { webview: { WebviewController: class {} } }, '@kit.ArkTS': { util: { generateRandomUUID: () => randomUUID() } },
    '../../../core/settings/AppAppearance': loadEts('entry/src/main/ets/core/settings/AppAppearance.ets'),
    '../../../vendor/chat-markdown/index': { renderWorkspaceMarkdown },
    '../../terminal/service/TerminalLinkService': { openTerminalLink: async (_context, url) => { external.push(url); } }
  };
  const exports = {};
  runEts(code, { exports, WebResourceResponse, require(name) { assert.ok(name in dependencies, name); return dependencies[name]; } });
  const preview = new exports.WorkspaceDocumentPreview();
  preview.source = '# 标题\n\n[external](https://example.org) [child](guide.md#step) ![image](logo.png)';
  preview.path = 'docs/README.md'; preview.scope = 'original-workspace';
  preview.onOpenFile = (...args) => files.push(args);
  preview.onImage = async (...args) => { images.push(args); return bitmap; };
  preview.getUIContext = () => ({ getHostContext: () => ({}) });
  preview.aboutToAppear();
  return { preview, external, files, images, address: preview.address };
}

test('ArkWeb serves an isolated document, never network URLs, and hands only clicked links back to the App', async () => {
  const h = harness();
  const { preview, address } = h;
  const html = await preview.response(request(address)).done;
  assert.equal(html.code, 200); assert.equal(html.mime, 'text/html'); assert.match(html.data, /<h1 id="标题">/);
  for (const url of ['https://example.org/tracking.png','file:///data/secret','about:blank',address+'/link/0'])
    assert.equal((await preview.response(request(url)).done).code, 404);
  assert.equal(preview.intercept(request(address+'#标题',{gesture:true})),false);
  for (const data of [{}, { main:false, gesture:true }, { gesture:true, redirect:true }])
    assert.equal(preview.intercept(request(address+'/link/0',data)),true);
  assert.deepEqual(h.external,[]);
  assert.equal(preview.intercept(request(address+'/link/0',{gesture:true})),true);
  assert.equal(preview.intercept(request(address+'/link/1',{gesture:true})),true);
  assert.deepEqual(h.external,['https://example.org']);
  assert.deepEqual(h.files,[['original-workspace','docs/guide.md','step']]);
});

test('images are bounded to listed assets, signature-checked, shared across repeat reads, and ignored when stale', async () => {
  const { preview, address, images } = harness();
  const first = preview.response(request(address+'/image/0',{main:false}));
  const duplicate = preview.response(request(address+'/image/0',{main:false}));
  const [image, repeat] = await Promise.all([first.done,duplicate.done]);
  assert.equal(image.mime,'image/png'); assert.equal(image.code,200); assert.deepEqual(Buffer.from(repeat.data),Buffer.from(bitmap));
  assert.deepEqual(images,[['original-workspace','docs/logo.png',1048576]]);
  assert.equal((await preview.response(request(address+'/image/9',{main:false})).done).code,404);
  assert.equal((await preview.response(request(address+'/image/0',{method:'POST',main:false})).done).code,404);
  preview.source = '![bad](anything.png)'; preview.prepare();
  preview.onImage = async () => new Uint8Array([60,115,118,103,62]);
  assert.equal((await preview.response(request(preview.address+'/image/0',{main:false})).done).code,404);
  preview.source = '![new](other.png)'; preview.prepare();
  let release;
  preview.onImage = () => new Promise(resolve => { release=resolve; });
  const stale = preview.response(request(preview.address+'/image/0',{main:false}));
  await Promise.resolve();
  preview.aboutToDisappear(); release(bitmap);
  assert.equal((await stale.done).code,404);
});
