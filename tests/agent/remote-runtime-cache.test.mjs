import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';

function harness(t, steps = [], payload = Buffer.from('runtime cache fixture')) {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-runtime-cache-'));
  t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
  const calls = [], reads = [], writes = [], progress = []; let cancelled = false, releases = 0, closes = 0;
  const fileIo = { OpenMode: { READ_ONLY: 1, READ_WRITE: 2, CREATE: 4 },
    accessSync: fs.existsSync, statSync: fs.statSync, listFileSync: fs.readdirSync, unlinkSync: fs.unlinkSync,
    renameSync: fs.renameSync, truncateSync: fs.ftruncateSync, fsyncSync: fs.fsyncSync,
    mkdirSync(p, recursive) {
      // HarmonyOS reports 13900015 even for an existing directory with recursion=true.
      if (fs.existsSync(p)) throw Object.assign(new Error('File exists'), { code: 13900015 });
      fs.mkdirSync(p, { recursive });
    },
    openSync(p, mode) { return { fd: fs.openSync(p, mode === 1 ? 'r' : fs.existsSync(p) ? 'r+' : 'w+') }; },
    closeSync(file) { fs.closeSync(file.fd); },
    readSync(fd, buffer, options) { reads.push(options.length); return fs.readSync(fd, Buffer.from(buffer), 0, options.length, options.offset); },
    writeSync(fd, buffer, options) { writes.push(options.length); return fs.writeSync(fd, Buffer.from(buffer), 0, options.length, options.offset); }
  };
  const rcp = {
    Request: class { constructor(address, method, headers, _body, _cookies, _range, config) { Object.assign(this, { address, method, headers, config }); } },
    createSession() {
      let aborted = false;
      return { cancel() { aborted = true; }, close() { closes++; }, async fetch(request) {
        calls.push(request); const step = steps.shift(); if (!step) throw Error('unexpected download');
        const result = typeof step === 'function' ? await step(request) : step;
        const events = request.config.tracing.httpEventsHandler;
        events.onStatusCodeReceive(result.status ?? 200); events.onHeaderReceive(result.headers ?? {});
        for (const chunk of result.chunks ?? [payload]) {
          events.onDataReceive(Uint8Array.from(chunk).buffer); if (aborted) throw Error('cancelled');
          if (result.afterChunk) result.afterChunk();
        }
        if (result.error) throw Error(result.error);
        return { statusCode: result.status ?? 200, headers: result.headers ?? {} };
      } };
    }
  };
  const cryptoFramework = { createMd() { const digest = createHash('sha256'); return {
    async update({ data }) { digest.update(data); }, async digest() { return { data: Uint8Array.from(digest.digest()) }; }
  }; } };
  const api = loadEts('entry/src/main/ets/core/agent/RemoteRuntimeCache.ets', {
    '@kit.ArkTS': { url: { URL } }, '@kit.CoreFileKit': { fileIo }, '@kit.CryptoArchitectureKit': { cryptoFramework },
    '@kit.RemoteCommunicationKit': { rcp }, '../network/NetworkProxyRuntime': { NetworkProxyRuntime: {
      async acquireLocal() { return { proxy: 'system', release() { releases++; } }; }
    } }
  }, { setInterval, clearInterval, ArrayBuffer, Uint8Array });
  const target = { platform: 'darwin-arm64', asset: 'remote/fixture.tar.gz', sha256: createHash('sha256').update(payload).digest('hex'), size: payload.length,
    urls: ['https://github.com/Nervlet/AgentGo-runtime/releases/download/runtime-fixture/fixture.tar.gz'] };
  const cache = new api.RemoteRuntimeCache({ cacheDir: directory }, () => cancelled, message => progress.push(message));
  return { api, cache, fileIo, target, directory: directory + '/remote-runtime', payload, calls, reads, writes, progress,
    cancel() { cancelled = true; }, get releases() { return releases; }, get closes() { return closes; } };
}
test('phone streams to disk, validates SHA256 and reuses the verified cache without network', async t => {
  const payload = Buffer.alloc(300000, 37), h = harness(t, [{ chunks: [payload.subarray(0, 50000), payload.subarray(50000)] }], payload);
  const first = await h.cache.acquire(h.target); assert.deepEqual(fs.readFileSync(first.path), payload);
  assert.ok(h.reads.every(length => length <= 65536)); assert.equal(h.releases, 1); assert.equal(h.closes, 1);
  first.release(); const second = await h.cache.acquire(h.target); second.release(); second.release();
  assert.equal(h.calls.length, 1); assert.ok(h.progress.some(message => message.includes('复用')));
});
test('Linux cache can prepare while a remote runtime download is still waiting', async t => {
  let release, entered;
  const started=new Promise(resolve=>entered=resolve);
  const h=harness(t,[()=>{entered();return new Promise(resolve=>{release=()=>resolve({});});},{}]);
  const remote=h.cache.acquire(h.target);await started;
  t.after(()=>release());
  const linux=new h.api.RemoteRuntimeCache({cacheDir:path.dirname(h.directory)},()=>false,()=>{},'linux-runtime');
  let timer;
  try {
    const image=await Promise.race([linux.acquire(h.target),new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error('Linux blocked behind SSH download')),2000);})]);
    assert.equal(path.basename(path.dirname(image.path)),'linux-runtime');image.release();
  } finally {clearTimeout(timer);release();(await remote).release();}
});
test('an existing cache directory accepts a different runtime without removing the previous archive', async t => {
  const h = harness(t, [{}]); fs.mkdirSync(h.directory);
  const previous = path.join(h.directory, 'a'.repeat(64) + '.tar.gz'); fs.writeFileSync(previous, 'previous runtime');
  const result = await h.cache.acquire(h.target); result.release();
  assert.deepEqual(fs.readFileSync(result.path), h.payload);
  assert.equal(fs.readFileSync(previous).toString(), 'previous runtime'); assert.equal(h.calls.length, 1);
});
test('a file occupying the cache directory is preserved and does not start a download', async t => {
  const h = harness(t); fs.writeFileSync(h.directory, 'keep this file');
  await assert.rejects(h.cache.acquire(h.target), /缓存位置不是目录/);
  assert.equal(fs.readFileSync(h.directory).toString(), 'keep this file'); assert.equal(h.calls.length, 0);
});
test('a cache directory created concurrently is reused after HarmonyOS reports File exists', async t => {
  const h = harness(t); const mkdir = h.fileIo.mkdirSync;
  h.fileIo.mkdirSync = (p, recursive) => {
    fs.mkdirSync(p); fs.writeFileSync(path.join(p, h.target.sha256 + '.tar.gz'), h.payload);
    mkdir(p, recursive);
  };
  const result = await h.cache.acquire(h.target); result.release();
  assert.deepEqual(fs.readFileSync(result.path), h.payload); assert.equal(h.calls.length, 0);
});
test('cache creation permission errors remain failures without starting a download', async t => {
  const h = harness(t); const error = Object.assign(new Error('Permission denied'), { code: 13900012 });
  h.fileIo.mkdirSync = () => { throw error; };
  await assert.rejects(h.cache.acquire(h.target), value => value === error);
  assert.equal(fs.existsSync(h.directory), false); assert.equal(h.calls.length, 0);
});
test('phone resumes a partial using Range and validates the exact Content-Range', async t => {
  const h = harness(t, [request => {
    assert.equal(request.headers.Range, 'bytes=5-');
    return { status: 206, headers: { 'Content-Range': `bytes 5-${h.target.size - 1}/${h.target.size}` }, chunks: [h.payload.subarray(5)] };
  }]);
  fs.mkdirSync(h.directory); fs.writeFileSync(path.join(h.directory, h.target.sha256 + '.partial'), h.payload.subarray(0, 5));
  const result = await h.cache.acquire(h.target); assert.deepEqual(fs.readFileSync(result.path), h.payload); result.release();
});
test('a server ignoring Range restarts the file instead of appending a second archive', async t => {
  const h = harness(t, [{ status: 200 }]); fs.mkdirSync(h.directory);
  fs.writeFileSync(path.join(h.directory, h.target.sha256 + '.partial'), h.payload.subarray(0, 5));
  const result = await h.cache.acquire(h.target); assert.equal(h.calls[0].headers.Range, 'bytes=5-');
  assert.deepEqual(fs.readFileSync(result.path), h.payload); result.release();
});
test('redirects are manual, HTTPS-only and do not write error bodies to the partial', async t => {
  const h = harness(t, [{ status: 302, headers: { Location: 'https://release-assets.githubusercontent.com/file?signed=yes' }, chunks: [Buffer.from('html')] }, {}]);
  const result = await h.cache.acquire(h.target); result.release(); assert.equal(h.calls.length, 2);
  assert.ok(h.calls.every(call => call.config.transfer.autoRedirect === false));
  assert.ok(h.calls.every(call => !('Authorization' in call.headers)));
  assert.deepEqual(fs.readFileSync(result.path), h.payload);
  for (const address of ['http://github.com/file', 'https://user:secret@github.com/file', 'https://github.com:444/file',
    'https://evil.example/file', 'https://cnb.cool.evil.example/file', 'https://127.0.0.1/file']) {
    assert.throws(() => h.api.runtimeDownloadAddress(address));
  }
});
test('SHA mismatch never promotes a downloaded executable and tries the second source', async t => {
  const h = harness(t, [{ chunks: [Buffer.alloc(21, 0)] }, {}]);
  h.target.urls.unshift('https://cnb.cool/Nervlet.AgentGo/remote-runtime/-/releases/download/v1.0.0/fixture.tar.gz');
  const result = await h.cache.acquire(h.target); result.release(); assert.equal(h.calls.length, 2);
  assert.deepEqual(fs.readFileSync(result.path), h.payload);
});
test('corrupted completed cache is discarded and reacquired', async t => {
  const h = harness(t, [{}]); fs.mkdirSync(h.directory);
  fs.writeFileSync(path.join(h.directory, h.target.sha256 + '.tar.gz'), Buffer.alloc(h.target.size, 0));
  const result = await h.cache.acquire(h.target); result.release(); assert.deepEqual(fs.readFileSync(result.path), h.payload);
});
test('oversized and invalid-range responses cannot publish a cache entry', async t => {
  for (const response of [{ chunks: [Buffer.alloc(100)] }, { status: 206, headers: { 'content-range': 'bytes 1-2/3' } }]) {
    const h = harness(t, [response]); await assert.rejects(h.cache.acquire(h.target), /下载或校验失败/);
    assert.equal(fs.existsSync(path.join(h.directory, h.target.sha256 + '.tar.gz')), false); assert.equal(h.releases, 1);
  }
});
test('interrupted phone download retains partial bytes and releases its proxy lease', async t => {
  const h = harness(t, [{ chunks: [Buffer.from('runtime')], error: 'network lost' }]);
  await assert.rejects(h.cache.acquire(h.target));
  assert.equal(fs.readFileSync(path.join(h.directory, h.target.sha256 + '.partial')).toString(), 'runtime');
  assert.equal(h.releases, 1); assert.equal(h.closes, 1);
});
test('cancellation stops cache preparation and never opens a second source', async t => {
  const h = harness(t, [{ chunks: [Buffer.from('runtime')], afterChunk() { h.cancel(); } }]);
  h.target.urls.push(h.target.urls[0]); await assert.rejects(h.cache.acquire(h.target), /暂停/);
  assert.equal(h.calls.length, 1); assert.equal(h.releases, 1);
});
test('concurrent requests for the same archive serialize and download only once', async t => {
  const h = harness(t, [{}]); const files = await Promise.all([h.cache.acquire(h.target), h.cache.acquire(h.target)]);
  assert.equal(files[0].path, files[1].path); assert.equal(h.calls.length, 1); files.forEach(file => file.release());
});
test('cache eviction removes only old runtime files, never unrelated cache data', async t => {
  const h = harness(t, [{}]); fs.mkdirSync(h.directory);
  const old = path.join(h.directory, 'a'.repeat(64) + '.tar.gz'); fs.closeSync(fs.openSync(old, 'w')); fs.truncateSync(old, 512 * 1024 ** 2);
  fs.writeFileSync(path.join(h.directory, 'keep-unrelated'), 'keep');
  const result = await h.cache.acquire(h.target); result.release(); assert.equal(fs.existsSync(old), false);
  assert.equal(fs.readFileSync(path.join(h.directory, 'keep-unrelated')).toString(), 'keep');
});
