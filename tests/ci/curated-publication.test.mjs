import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { prepareCuratedPublication, publishCuratedPlugins } from '../../scripts/ci/publish-curated-plugins.mjs';
async function fixture(t) {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'agentgo-curated-publish-')); t.after(() => fs.rm(directory, { recursive: true, force: true }));
  const prepared = await prepareCuratedPublication(directory), actions = [], assets = [];
  let release, pointer = null;
  const api = async (method, route, data, file) => {
    actions.push({ method, route });
    if (route.startsWith('/contents/') && method === 'GET') return pointer;
    if (route.startsWith('/contents/') && method === 'PUT') { pointer = data; return {}; }
    if (method === 'GET' && route.includes('/assets')) return assets;
    if (method === 'GET' && route.startsWith('/releases/tags/')) return release ?? null;
    if (method === 'GET') return route.startsWith('/releases?') ? [] : null;
    if (route === '/releases') return release = { id: 1, ...data, html_url: 'https://github.com/Nervlet/AgentGo-runtime/releases/tag/' + prepared.tag };
    if (file) { const descriptor = prepared.files.find(item => item.name === path.basename(file)); const asset = { ...descriptor, digest: 'sha256:' + descriptor.sha256, state: 'uploaded' }; assets.push(asset); return asset; }
    if (method === 'PATCH') return release = { ...release, ...data };
    throw Error('Unexpected fixture request');
  };
  const request = async url => new Response(await fs.readFile(path.join(prepared.directory, url.split('/').at(-1))));
  return { prepared, actions, api, request, pointer: () => pointer };
}
test('curated publication verifies immutable assets before moving the catalog pointer', async t => {
  const h = await fixture(t); await publishCuratedPlugins({ ...h, commit: 'a'.repeat(40) });
  assert.equal(h.actions.at(-1).method, 'PUT'); assert.ok(h.pointer().content);
  assert.ok(h.prepared.catalog.plugins.every(entry => Object.values(entry.files).every(file => file.url.includes(h.prepared.tag))));
});
test('public download corruption leaves the current update pointer untouched', async t => {
  const h = await fixture(t);
  await assert.rejects(publishCuratedPlugins({ ...h, commit: 'a'.repeat(40), request: async () => new Response('corrupt') }), /checksum/);
  assert.equal(h.pointer(), null); assert.ok(!h.actions.some(action => action.method === 'PUT'));
});
