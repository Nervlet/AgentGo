import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { manifestFor, VERSION, NODE_VERSION, writeClientRuntimeManifest } from '../../scripts/prepare-agent-runtime.mjs';
import { clientRuntimeManifest, CNB_RUNTIME_REPOSITORY } from '../../scripts/runtime-distribution.mjs';
import { validateRuntimeAssets, collectRuntimeAssets } from '../../scripts/ci/runtime-assets.mjs';
import { publishGithubRuntime, prunePreviewRuntime } from '../../scripts/ci/publish-runtime.mjs';
import { cnbApi, putCnbAsset, verifyCnbPublicFile, publishCnbRuntime, pruneCnbPreviewRuntime, mirrorDescriptor } from '../../scripts/ci/publish-cnb-runtime.mjs';
const sha = bytes => createHash('sha256').update(bytes).digest('hex');
function fixture(t, revision = '') {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-runtime-release-')); t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const directory = path.join(root, 'runtime'); fs.mkdirSync(directory);
  const targets = ['darwin-arm64', 'linux-x64', 'linux-arm64'].map(platform => {
    // Isolated non-runnable fixture. Never uploaded to a real release.
    const bytes = Buffer.from('publisher fixture ' + platform + revision), digest = sha(bytes);
    const name = `nervlet-remote-${VERSION}-${platform}-${digest.slice(0, 12)}.tar.gz`; fs.writeFileSync(path.join(directory, name), bytes);
    return { platform, asset: 'remote/' + name, sha256: digest, size: bytes.length };
  });
  const manifest = { ...manifestFor(targets), nodeVersion: NODE_VERSION, sdkVersion: '0.87.0', sourceSha256: 'a'.repeat(64) };
  fs.writeFileSync(path.join(directory, 'manifest.json'), JSON.stringify(manifest));
  return { root, directory, manifest };
}
function github() {
  let release = null, assets = [], sequence = 1; const calls = [];
  const h = { calls, get release() { return release; }, get assets() { return assets; }, fail: () => false };
  h.api = async (method, route, data, file) => {
    calls.push({ method, route, data, file }); if (h.fail(method, route)) throw Error('simulated failure');
    if (method === 'GET' && route.startsWith('/releases/tags/')) return release?.draft ? null : release;
    if (method === 'GET' && route.startsWith('/releases?')) return release ? [release] : [];
    if (method === 'GET' && route.startsWith('/git/ref/')) return null;
    if (method === 'POST' && route === '/releases') return release = { ...data, id: 1 };
    if (method === 'GET' && route.startsWith('/releases/1/assets?')) return assets.slice();
    if (method === 'POST' && file) {
      const bytes = fs.readFileSync(file), name = new URL('https://example.org' + route).searchParams.get('name');
      const asset = { id: sequence++, name, size: bytes.length, digest: 'sha256:' + sha(bytes), state: 'uploaded' }; assets.push(asset); return asset;
    }
    if (method === 'DELETE' && route.startsWith('/releases/assets/')) { assets = assets.filter(asset => asset.id !== Number(route.split('/').at(-1))); return null; }
    if (method === 'PATCH' && route === '/releases/1') return release = { ...release, ...data };
    assert.fail(method + ' ' + route);
  };
  return h;
}
function cnb() {
  let release = null, upload = null; const calls = []; const payloads = new Map();
  const h = { calls, payloads, fail: () => false, get release() { return release; }, set release(value) { release = value; } };
  h.api = async (method, route, data) => {
    calls.push({ method, route, data }); if (h.fail(method, route, data)) throw Error('simulated failure');
    if (method === 'GET' && route.startsWith('/releases/tags/')) return release;
    if (method === 'GET' && route.startsWith('/releases?')) return release ? [release] : [];
    if (method === 'POST' && route === '/releases') return release = { ...data, id: 'release-id', assets: [] };
    if (method === 'POST' && route.endsWith('/asset-upload-url')) {
      assert.equal(data.overwrite, false); assert.equal(data.ttl, 0); upload = data;
      return { upload_url: 'https://files.cos.ap-guangzhou.myqcloud.com/' + data.asset_name + '?signed=yes',
        verify_url: 'https://api.cnb.cool/' + CNB_RUNTIME_REPOSITORY + '/-/releases/release-id/asset-upload-confirmation/token/' + data.asset_name };
    }
    if (method === 'POST' && route.includes('/asset-upload-confirmation/')) {
      assert.ok(route.endsWith('?ttl=0')); const bytes = payloads.get(upload.asset_name);
      release.assets.push({ id: upload.asset_name, name: upload.asset_name, size: bytes.length, hash_algo: 'sha256', hash_value: sha(bytes) }); return null;
    }
    if (method === 'DELETE' && route.includes('/assets/')) { release.assets = release.assets.filter(asset => asset.id !== route.split('/').at(-1)); return null; }
    if (method === 'PATCH') return release = { ...release, ...data };
    assert.fail(method + ' ' + route);
  };
  h.put = async (address, file) => payloads.set(new URL(address).pathname.slice(1), fs.readFileSync(file));
  h.verify = async (_tag, file) => { assert.equal(sha(payloads.get(file.name)), file.sha256); };
  return h;
}
test('Dev uses one rolling release; stable clients pin numbered CNB and GitHub releases', t => {
  const { manifest } = fixture(t), dev = clientRuntimeManifest(manifest), stable = clientRuntimeManifest(manifest, 'v1.2.3');
  assert.equal(dev.targets[0].urls.length, 2); assert.equal(stable.targets[0].urls.length, 2);
  assert.match(stable.targets[0].urls[0], /cnb.cool\/Nervlet.AgentGo\/remote-runtime\/-\/releases\/download\/v1.2.3\//);
  assert.match(stable.targets[0].urls[1], /download\/v1.2.3\//);
  assert.match(dev.targets[0].urls[0], /cnb.cool.*download\/prerelease\//);
  assert.match(dev.targets[0].urls[1], /github.com.*download\/prerelease\//);
  assert.throws(() => clientRuntimeManifest(manifest, 'latest')); assert.throws(() => clientRuntimeManifest(manifest, 'v1.2.3-dev.1'));
  const changed = manifestFor(manifest.targets.map(target => ({ ...target, sha256: 'b'.repeat(64) })));
  assert.notEqual(changed.releaseTag, manifest.releaseTag);
});
test('runtime payload gate refuses corrupt archives, extra files, wrong metadata and symlinks', async t => {
  const h = fixture(t); await validateRuntimeAssets(h.directory);
  const file = path.join(h.directory, h.manifest.targets[0].asset.slice(7)), bytes = fs.readFileSync(file);
  fs.writeFileSync(file, 'tampered'); await assert.rejects(validateRuntimeAssets(h.directory), /checksum/); fs.writeFileSync(file, bytes);
  fs.writeFileSync(path.join(h.directory, 'secret'), 'never publish'); await assert.rejects(validateRuntimeAssets(h.directory), /Unexpected/); fs.unlinkSync(path.join(h.directory, 'secret'));
  const outside = path.join(h.root, 'outside'); fs.renameSync(file, outside); fs.symlinkSync(outside, file);
  await assert.rejects(validateRuntimeAssets(h.directory), /checksum/);
});
test('HAP resource preparation writes only the pinned manifest; archives stay in separate staging', async t => {
  const h = fixture(t), resources = path.join(h.root, 'rawfile'), output = path.join(h.root, 'upload');
  await writeClientRuntimeManifest(h.manifest, 'v1.2.3', resources);
  assert.deepEqual(fs.readdirSync(resources), ['manifest.json']);
  await collectRuntimeAssets(h.directory, output); assert.equal(fs.readdirSync(output).length, 4);
  assert.equal(JSON.parse(fs.readFileSync(path.join(resources, 'manifest.json'))).targets[0].urls.length, 2);
});
test('GitHub runtime uploads and verifies all files before publication, and retries idempotently', async t => {
  const h = fixture(t), g = github(); const result = await publishGithubRuntime({ api: g.api, directory: h.directory, commit: 'a'.repeat(40) });
  assert.equal(g.release.draft, false); assert.equal(g.release.prerelease, true); assert.equal(g.release.make_latest, 'false');
  const published = g.calls.findIndex(call => call.method === 'PATCH'); assert.equal(g.calls.slice(0, published).filter(call => call.file).length, 4);
  const uploads = g.calls.filter(call => call.file).length; await publishGithubRuntime({ api: g.api, directory: h.directory, commit: 'b'.repeat(40) });
  assert.equal(g.calls.filter(call => call.file).length, uploads);
  g.assets[0].digest = 'sha256:' + '0'.repeat(64);
  await assert.rejects(publishGithubRuntime({ api: g.api, directory: h.directory, commit: 'a'.repeat(40) }), /checksum/);
});
test('an interrupted GitHub upload remains a draft and can resume without deleting old runtimes', async t => {
  const h = fixture(t), g = github(); let failed = false;
  g.fail = (method, route) => { if (!failed && method === 'POST' && route.includes('linux-x64')) { failed = true; return true; } return false; };
  await assert.rejects(publishGithubRuntime({ api: g.api, directory: h.directory, commit: 'a'.repeat(40) })); assert.equal(g.release.draft, true);
  await publishGithubRuntime({ api: g.api, directory: h.directory, commit: 'a'.repeat(40) }); assert.equal(g.assets.length, 4);
  assert.equal(g.calls.some(call => call.method === 'DELETE'), false);
});
test('runtime releases not owned by this workflow fail closed', async t => {
  const h = fixture(t), g = github(); await publishGithubRuntime({ api: g.api, directory: h.directory, commit: 'a'.repeat(40) });
  g.release.body = 'unrelated release'; await assert.rejects(publishGithubRuntime({ api: g.api, directory: h.directory, commit: 'a'.repeat(40) }), /not owned/);
});
test('CNB publishes numbered stable mirrors with permanent attachments and anonymous verification', async t => {
  const h = fixture(t), result = await validateRuntimeAssets(h.directory), mirror = cnb();
  await assert.rejects(publishCnbRuntime({ api: mirror.api, directory: h.directory, tag: 'latest', result }), /Invalid CNB runtime tag/);
  await publishCnbRuntime({ api: mirror.api, directory: h.directory, tag: 'v1.2.3', result, put: mirror.put, verify: mirror.verify });
  assert.deepEqual(mirrorDescriptor(mirror.release), { releaseTag: result.manifest.releaseTag, files: result.files });
  assert.equal(mirror.release.draft, false); assert.equal(mirror.release.prerelease, false); assert.equal(mirror.release.assets.length, 4);
  const uploads = mirror.calls.filter(call => call.route.endsWith('/asset-upload-url')).length;
  await publishCnbRuntime({ api: mirror.api, directory: h.directory, tag: 'v1.2.3', result, put: mirror.put, verify: mirror.verify });
  assert.equal(mirror.calls.filter(call => call.route.endsWith('/asset-upload-url')).length, uploads);
});
test('CNB API never forwards its token to signed storage URLs and errors omit credentials', async t => {
  let options;
  const api = cnbApi(CNB_RUNTIME_REPOSITORY, 'synthetic-token', async (_address, input) => { options = input; return { ok: false, status: 403 }; });
  await assert.rejects(api('POST', '/releases', {}), error => !error.message.includes('synthetic-token'));
  assert.equal(options.headers.Authorization, 'Bearer synthetic-token'); assert.equal(options.redirect, 'error');
  const h = fixture(t), file = path.join(h.directory, 'manifest.json');
  await putCnbAsset('https://files.cos.ap-guangzhou.myqcloud.com/upload?signed=yes', file, async (_url, input) => {
    assert.equal(input.headers.Authorization, undefined); assert.equal(input.redirect, 'error'); for await (const _chunk of input.body) { /* Consume the upload stream before fixture cleanup. */ } return { ok: true };
  });
  await assert.rejects(putCnbAsset('https://evil.example/upload', file), /Invalid/);
});
test('public mirror verifier rejects HTTPS downgrades and corrupted downloads without sending a token', async () => {
  const bytes = Buffer.from('archive'), file = { name: 'runtime.tar.gz', size: bytes.length, sha256: sha(bytes) };
  let calls = 0;
  await verifyCnbPublicFile('v1.2.3', file, async (_url, options) => {
    assert.equal(options.headers.Authorization, undefined); calls++;
    return calls === 1 ? new Response(null, { status: 302, headers: { location: 'https://files.cos.ap-guangzhou.myqcloud.com/archive' } }) : new Response(bytes);
  });
  assert.equal(calls, 2);
  await assert.rejects(verifyCnbPublicFile('v1.2.3', file, async () => new Response(null, { status: 302, headers: { location: 'http://cnb.cool/file' } })), /Invalid/);
  await assert.rejects(verifyCnbPublicFile('v1.2.3', file, async () => new Response(Buffer.from('corrupt'))), /checksum/);
});
test('preview rollover retains old bytes on upload failure and prunes only after HAP success', async t => {
  const first = fixture(t), next = fixture(t, 'next'), g = github(), commit = 'a'.repeat(40);
  await publishGithubRuntime({ api: g.api, directory: first.directory, commit });
  const old = g.assets.map(asset => asset.name), oldBody = g.release.body;
  g.fail = (method, route) => method === 'POST' && route.includes('linux-x64');
  await assert.rejects(publishGithubRuntime({ api: g.api, directory: next.directory, commit }));
  assert.equal(g.release.body, oldBody);
  assert.ok(old.every(name => g.assets.some(asset => asset.name === name)));
  g.fail = () => false;
  await publishGithubRuntime({ api: g.api, directory: next.directory, commit });
  assert.equal(g.calls.filter(call => call.method === 'POST' && call.route === '/releases').length, 1);
  assert.equal(g.release.tag_name, 'prerelease');
  assert.ok(old.every(name => g.assets.some(asset => asset.name === name)));
  await assert.rejects(prunePreviewRuntime({ api: g.api, directory: first.directory, commit }), /changed/);
  assert.equal(await prunePreviewRuntime({ api: g.api, directory: next.directory, commit }), 4);
  assert.equal(g.assets.length, 4);
  assert.ok(old.every(name => !g.assets.some(asset => asset.name === name)));
  assert.equal(await prunePreviewRuntime({ api: g.api, directory: next.directory, commit }), 0);
});
test('numbered GitHub releases are permanent, idempotent and refuse different contents', async t => {
  const h = fixture(t), g = github(), directory = path.join(h.root, 'stable'), commit = 'a'.repeat(40);
  await collectRuntimeAssets(h.directory, directory, 'v1.2.3');
  const result = await publishGithubRuntime({ api: g.api, directory, commit, stableTag: 'v1.2.3' });
  assert.equal(g.release.tag_name, 'v1.2.3'); assert.equal(g.release.prerelease, false);
  assert.ok(result.manifest.targets.every(target => target.urls.every(url => url.includes('/v1.2.3/'))));
  const mutations = () => g.calls.filter(call => call.method !== 'GET').length;
  const count = mutations(); await publishGithubRuntime({ api: g.api, directory, commit, stableTag: 'v1.2.3' });
  assert.equal(mutations(), count);
  await assert.rejects(publishGithubRuntime({ api: g.api, directory, commit: 'b'.repeat(40), stableTag: 'v1.2.3' }), /different stable/);
  assert.equal(mutations(), count);
  await assert.rejects(prunePreviewRuntime({ api: g.api, directory: h.directory, commit }), /changed/);
  assert.equal(g.calls.some(call => call.method === 'DELETE'), false);
});
test('preview cleanup refuses foreign assets and a changed publication', async t => {
  const h = fixture(t), g = github(), commit = 'a'.repeat(40);
  await publishGithubRuntime({ api: g.api, directory: h.directory, commit });
  g.assets.push({ id: 999, name: 'manual-file.txt' });
  await assert.rejects(prunePreviewRuntime({ api: g.api, directory: h.directory, commit }), /Unexpected asset/);
  await assert.rejects(prunePreviewRuntime({ api: g.api, directory: h.directory, commit: 'b'.repeat(40) }), /changed/);
  assert.equal(g.calls.some(call => call.method === 'DELETE'), false);
});
test('stable publication uses the same pinned manifest and archives on GitHub and CNB', async t => {
  const h = fixture(t), g = github(), mirror = cnb(), directory = path.join(h.root, 'stable');
  await collectRuntimeAssets(h.directory, directory, 'v1.2.3');
  const result = await publishGithubRuntime({ api: g.api, directory, commit: 'a'.repeat(40), stableTag: 'v1.2.3' });
  await publishCnbRuntime({ api: mirror.api, directory, tag: 'v1.2.3', result, put: mirror.put, verify: mirror.verify });
  assert.deepEqual(JSON.parse(mirror.payloads.get('manifest.json')), result.manifest);
  for (const file of result.files) assert.equal(sha(mirror.payloads.get(file.name)), g.assets.find(asset => asset.name === file.name).digest.slice(7));
  const mutations = () => mirror.calls.filter(call => call.method !== 'GET').length;
  const count = mutations();
  await assert.rejects(publishCnbRuntime({ api: mirror.api, directory, tag: 'v1.2.3', result: { ...result, manifest: { ...result.manifest, releaseTag: 'runtime-' + 'b'.repeat(64) } } }), /different CNB/);
  assert.equal(mutations(), count);
  mirror.release.assets.pop();
  await assert.rejects(publishCnbRuntime({ api: mirror.api, directory, tag: 'v1.2.3', result }), /incomplete/);
  assert.equal(mutations(), count);
});

test('CNB rolling preview keeps old attachments on failure and cleans only the matching publication', async t => {
  const first = fixture(t), next = fixture(t, 'next'), mirror = cnb(), g = github(), commit = 'a'.repeat(40);
  const publish = async (directory, verify = mirror.verify) => {
    const result = await publishGithubRuntime({ api: g.api, directory, commit });
    await publishCnbRuntime({ api: mirror.api, directory, tag: 'prerelease', result, commit, put: mirror.put, verify });
    return result;
  };
  await publish(first.directory);
  const old = mirror.release.assets.map(asset => asset.name), oldBody = mirror.release.body;
  assert.equal(mirror.release.prerelease, true);
  assert.ok(old.some(name => /^manifest-[a-f0-9]{64}\.json$/.test(name)));
  mirror.fail = (method, route, data) => method === 'POST' && route.endsWith('/asset-upload-url') && data.asset_name.includes('linux-x64');
  await assert.rejects(publish(next.directory), /simulated failure/);
  assert.equal(mirror.release.body, oldBody);
  assert.ok(old.every(name => mirror.release.assets.some(asset => asset.name === name)));
  assert.equal(mirror.calls.some(call => call.method === 'DELETE'), false);
  mirror.fail = () => false;
  await assert.rejects(publish(next.directory, async () => { throw Error('anonymous download failed'); }), /anonymous download failed/);
  assert.ok(old.every(name => mirror.release.assets.some(asset => asset.name === name)));
  const result = await publish(next.directory);
  assert.equal(mirror.calls.filter(call => call.method === 'POST' && call.route === '/releases').length, 1);
  assert.equal(mirror.release.tag_name, 'prerelease');
  const raw = await validateRuntimeAssets(next.directory);
  await assert.rejects(pruneCnbPreviewRuntime({ api: mirror.api, result, commit: 'b'.repeat(40) }), /changed/);
  await assert.rejects(pruneCnbPreviewRuntime({ api: mirror.api, result: await validateRuntimeAssets(first.directory), commit }), /changed/);
  assert.equal(await pruneCnbPreviewRuntime({ api: mirror.api, result: raw, commit }), 4);
  assert.equal(mirror.release.assets.length, 4);
  assert.equal(await pruneCnbPreviewRuntime({ api: mirror.api, result, commit }), 0);
  for (const file of result.files) assert.equal(sha(mirror.payloads.get(file.name)), g.assets.find(asset => asset.name === file.name).digest.slice(7));
  mirror.release.assets.push({ id: 'foreign', name: 'manual.txt' });
  await assert.rejects(pruneCnbPreviewRuntime({ api: mirror.api, result, commit }), /Unexpected asset/);
});
test('CNB preview refuses unowned releases and stops cleanup when publication changes', async t => {
  const h = fixture(t), next = fixture(t, 'next'), mirror = cnb(), commit = 'a'.repeat(40);
  const result = await validateRuntimeAssets(h.directory);
  const publish = (directory, result) => publishCnbRuntime({ api: mirror.api, directory, tag: 'prerelease', result, commit, put: mirror.put, verify: mirror.verify });
  await publish(h.directory, result);
  const body = mirror.release.body;
  mirror.release.body = 'unrelated';
  await assert.rejects(publish(h.directory, result), /not owned/);
  mirror.release.body = body;
  const nextResult = await validateRuntimeAssets(next.directory);
  await publish(next.directory, nextResult);
  let reads = 0;
  const changing = async (method, route, data) => {
    if (method === 'GET' && ++reads === 2) mirror.release.body = 'concurrent publication';
    return mirror.api(method, route, data);
  };
  await assert.rejects(pruneCnbPreviewRuntime({ api: changing, result: nextResult, commit }), /changed during cleanup/);
  assert.equal(mirror.calls.some(call => call.method === 'DELETE'), false);
});
