import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { embeddedCatalog, validateCatalog, digest, releaseDigest, versionCompare } from '../../packages/remote/src/curated-catalog.mjs';
import { githubApi, releaseByTag } from './publish-release.mjs';
import { githubRuntimeAssets, checkGithubRuntimeAsset } from './publish-runtime.mjs';
import { GITHUB_RUNTIME_REPOSITORY } from '../runtime-distribution.mjs';

const root = fileURLToPath(new URL('../../', import.meta.url));
const marker = '<!-- agentgo-curated-plugins -->';
export async function prepareCuratedPublication(base = path.join(root, '.agent-runtime-cache/curated-releases')) {
  const catalog = await embeddedCatalog();
  const tag = 'plugins-' + digest(JSON.stringify(catalog));
  const directory = path.join(base, tag), files = [];
  await fs.mkdir(directory, { recursive: true });
  for (const entry of catalog.plugins) {
    for (const [name, descriptor] of Object.entries(entry.files)) {
      const bytes = await fs.readFile(path.join(root, 'plugins/packages', entry.id, name));
      if (bytes.length !== descriptor.size || digest(bytes) !== descriptor.sha256) throw Error('Curated catalog is stale: ' + entry.id + '/' + name);
      const assetName = entry.id + '-' + name;
      await fs.writeFile(path.join(directory, assetName), bytes);
      files.push({ name: assetName, sha256: descriptor.sha256, size: bytes.length });
      descriptor.url = `https://github.com/${GITHUB_RUNTIME_REPOSITORY}/releases/download/${tag}/${assetName}`;
    }
    const name = entry.id + '-MIT.txt', bytes = await fs.readFile(path.join(root, 'plugins/licenses', entry.id === 'web-access' ? 'pi-web-access-MIT.txt' : name));
    await fs.writeFile(path.join(directory, name), bytes); files.push({ name, size: bytes.length, sha256: digest(bytes) });
  }
  const bytes = Buffer.from(JSON.stringify(catalog, null, 2) + '\n');
  await fs.writeFile(path.join(directory, 'catalog.json'), bytes);
  files.push({ name: 'catalog.json', size: bytes.length, sha256: digest(bytes) });
  validateCatalog(catalog);
  return { tag, catalog, directory, files };
}
function validateAdvance(before, after) {
  if (!before) return;
  validateCatalog(before);
  for (const entry of after.plugins) {
    const old = before.plugins.find(item => item.id === entry.id);
    if (versionCompare(entry.version, old.version) < 0 || (entry.version === old.version && releaseDigest(entry) !== releaseDigest(old)))
      throw Error('Refusing to downgrade or replace a published plugin version: ' + entry.id);
  }
}
export async function publishCuratedPlugins({ api, prepared, commit, request = fetch }) {
  if (!/^[a-f0-9]{40}$/.test(commit ?? '')) throw Error('Curated publication requires a source commit identity');
  const { tag, catalog, directory, files } = prepared;
  const current = await api('GET', '/contents/plugins/catalog.json?ref=main');
  const previous = current ? JSON.parse(Buffer.from(current.content, 'base64').toString('utf8')) : null;
  validateAdvance(previous, catalog);
  for (const file of files) {
    const bytes = await fs.readFile(path.join(directory, file.name));
    if (bytes.length !== file.size || digest(bytes) !== file.sha256) throw Error('Curated payload changed after preparation');
  }
  let release = await releaseByTag(api, tag);
  if (release && !release.body?.includes(marker)) throw Error('Plugin release is not owned by this workflow');
  if (!release) {
    if (await api('GET', '/git/ref/tags/' + tag)) throw Error('Plugin tag exists without a workflow-owned release');
    release = await api('POST', '/releases', { tag_name: tag, target_commitish: 'main', name: 'AgentGo curated plugins',
      body: marker + '\nSource/base commit: ' + commit + '\n' + catalog.plugins.map(entry => entry.id + ' ' + entry.version + ' (upstream ' + entry.upstreamVersion + ')').join('\n'),
      draft: true, prerelease: false, make_latest: 'false' });
  }
  const existing = await githubRuntimeAssets(api, release);
  if (existing.some(asset => !files.some(file => file.name === asset.name))) throw Error('Unexpected asset in immutable plugin release');
  for (const file of files) {
    const asset = existing.find(item => item.name === file.name);
    if (asset) checkGithubRuntimeAsset(asset, file);
    else {
      if (!release.draft) throw Error('Published plugin release is incomplete');
      checkGithubRuntimeAsset(await api('POST', `/releases/${release.id}/assets?name=${encodeURIComponent(file.name)}`, undefined, path.join(directory, file.name)), file);
    }
  }
  if (release.draft) release = await api('PATCH', '/releases/' + release.id, { draft: false, make_latest: 'false' });
  if (release.draft) throw Error('Plugin release was not published');
  for (const file of files) {
    const response = await request(`https://github.com/${GITHUB_RUNTIME_REPOSITORY}/releases/download/${tag}/${file.name}`, { signal: AbortSignal.timeout(60000) });
    if (!response.ok) throw Error('Public plugin download is unavailable');
    const bytes = Buffer.from(await response.arrayBuffer());
    if (bytes.length !== file.size || digest(bytes) !== file.sha256) throw Error('Public plugin download checksum mismatch');
  }
  // Move the update pointer only after every immutable download is public and verified.
  if (!previous || JSON.stringify(previous) !== JSON.stringify(catalog)) await api('PUT', '/contents/plugins/catalog.json', {
    branch: 'main', message: 'Update curated plugin catalog', content: Buffer.from(JSON.stringify(catalog, null, 2) + '\n').toString('base64'),
    ...(current ? { sha: current.sha } : {}) });
  return release.html_url;
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const publish = process.argv.length === 3 && process.argv[2] === '--publish';
  if (process.argv.length > (publish ? 3 : 2)) throw Error('Usage: node scripts/ci/publish-curated-plugins.mjs [--publish]');
  const prepared = await prepareCuratedPublication();
  if (!publish) console.log('Prepared curated publication: ' + prepared.directory);
  else {
    const identity = spawnSync('git', ['rev-parse', 'HEAD'], { encoding: 'utf8', cwd: root });
    if (identity.status !== 0) throw Error('Cannot identify source commit');
    let token = process.env.RUNTIME_GITHUB_TOKEN;
    if (!token) {
      const auth = spawnSync('gh', ['auth', 'token', '--hostname', 'github.com'], { encoding: 'utf8' });
      if (auth.status !== 0 || !auth.stdout.trim()) throw Error('Authenticate gh or provide RUNTIME_GITHUB_TOKEN');
      token = auth.stdout.trim();
    }
    console.log('Published curated plugins: ' + await publishCuratedPlugins({ api: githubApi(GITHUB_RUNTIME_REPOSITORY, token), prepared, commit: identity.stdout.trim() }));
  }
}
