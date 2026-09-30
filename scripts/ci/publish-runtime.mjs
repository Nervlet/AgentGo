import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { validatePreparedRuntime } from '../prepare-agent-runtime.mjs';
import { validateRuntimeAssets } from './runtime-assets.mjs';
import { githubApi, releaseByTag } from './publish-release.mjs';
import { currentPlan } from './release-plan.mjs';
import { publishCnbRuntime, cleanupCnbRuntimes, cnbApi } from './publish-cnb-runtime.mjs';
import { GITHUB_RUNTIME_REPOSITORY, CNB_RUNTIME_REPOSITORY, RUNTIME_DIRECTORY } from '../runtime-distribution.mjs';

export const RUNTIME_MARKER = '<!-- agentgo-runtime-workflow -->';
export async function githubRuntimeAssets(api, release) {
  const assets = [];
  for (let page = 1; page <= 100; page++) {
    const batch = await api('GET', `/releases/${release.id}/assets?per_page=100&page=${page}`);
    assets.push(...batch);
    if (batch.length < 100) return assets;
  }
  throw Error('Too many runtime assets');
}
export function checkGithubRuntimeAsset(asset, file) {
  if (!asset || asset.size !== file.size || asset.digest !== 'sha256:' + file.sha256 || asset.state !== 'uploaded')
    throw Error('GitHub runtime asset checksum/size mismatch: ' + file.name);
}
/** Dedicated immutable releases keep older Dev clients working despite a rolling HAP prerelease. */
export async function publishGithubRuntime({ api, directory, commit }) {
  if (!/^[a-f0-9]{40}$/.test(commit ?? '')) throw Error('Runtime publication requires a commit identity');
  const { manifest, files } = await validateRuntimeAssets(directory);
  const tag = manifest.releaseTag;
  let release = await releaseByTag(api, tag);
  if (release && !release.body?.includes(RUNTIME_MARKER)) throw Error('Runtime release is not owned by this workflow');
  if (!release) {
    if (await api('GET', '/git/ref/tags/' + tag)) throw Error('Runtime tag exists without a workflow-owned release');
    release = await api('POST', '/releases', { tag_name: tag, target_commitish: 'main', name: 'AgentGo Remote ' + manifest.version + ' · ' + tag.slice(8, 20),
      body: `${RUNTIME_MARKER}\nApp source/base commit: ${commit}\nSource SHA-256: ${manifest.sourceSha256}\nProtocol version: ${manifest.version}\n`,
      draft: true, prerelease: true, make_latest: 'false' });
  }
  const existing = await githubRuntimeAssets(api, release);
  if (existing.some(asset => !files.some(file => file.name === asset.name))) throw Error('Unexpected asset in immutable runtime release');
  for (const file of files) {
    const asset = existing.find(asset => asset.name === file.name);
    if (asset) checkGithubRuntimeAsset(asset, file);
    else {
      if (!release.draft) throw Error('Published runtime release is incomplete; refusing to mutate it');
      checkGithubRuntimeAsset(await api('POST', `/releases/${release.id}/assets?name=${encodeURIComponent(file.name)}`, undefined, path.join(directory, file.name)), file);
    }
  }
  if (release.draft) release = await api('PATCH', '/releases/' + release.id, { draft: false, prerelease: true, make_latest: 'false' });
  if (release.draft) throw Error('Runtime release was not published');
  const uploaded = await githubRuntimeAssets(api, release);
  for (const file of files) checkGithubRuntimeAsset(uploaded.find(asset => asset.name === file.name), file);
  return { manifest, files, release };
}
export async function verifyGithubRuntime(api, descriptor) {
  const release = await releaseByTag(api, descriptor.releaseTag);
  if (!release || release.draft || !release.body?.includes(RUNTIME_MARKER)) return false;
  const assets = await githubRuntimeAssets(api, release);
  return descriptor.files.every(file => {
    try { checkGithubRuntimeAsset(assets.find(asset => asset.name === file.name), file); return true; } catch { return false; }
  });
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const local = process.argv.length === 3 && process.argv[2] === '--local';
  if (process.argv.length > (local ? 3 : 2)) throw Error('Usage: node scripts/ci/publish-runtime.mjs [--local]');
  if (!local && process.env.GITHUB_REPOSITORY !== 'Nervlet/AgentGo') throw Error('Unexpected runtime source repository');
  let token = process.env.RUNTIME_GITHUB_TOKEN;
  let plan;
  if (local) {
    if (process.env.GITHUB_ACTIONS === 'true') throw Error('Local runtime publication is not a CI fallback');
    await validatePreparedRuntime();
    const commit = spawnSync('git', ['rev-parse', 'HEAD'], { encoding: 'utf8' });
    if (commit.status !== 0) throw Error('Cannot identify local source commit');
    plan = { sha: commit.stdout.trim(), preview: true };
    if (!token) {
      const auth = spawnSync('gh', ['auth', 'token', '--hostname', 'github.com'], { encoding: 'utf8' });
      if (auth.status !== 0 || !auth.stdout.trim()) throw Error('Authenticate gh or provide RUNTIME_GITHUB_TOKEN before publishing a local Dev runtime');
      token = auth.stdout.trim();
    }
  } else plan = currentPlan();
  const api = githubApi(GITHUB_RUNTIME_REPOSITORY, token);
  const directory = path.resolve(local ? RUNTIME_DIRECTORY : 'runtime-assets');
  const result = await publishGithubRuntime({ api, directory, commit: plan.sha });
  console.log('Published immutable GitHub runtime: ' + result.manifest.releaseTag);
  if (!plan.preview) {
    const cnb = cnbApi(CNB_RUNTIME_REPOSITORY, process.env.CNB_RELEASE_TOKEN);
    try {
      await cleanupCnbRuntimes({ api: cnb, protectedTag: plan.tag, reserveBytes: result.files.reduce((sum, file) => sum + file.size, 0),
        verifyBackup: descriptor => verifyGithubRuntime(api, descriptor) });
    } catch { console.warn('CNB pre-upload capacity cleanup needs attention; only verified mirrors may be retired.'); }
    await publishCnbRuntime({ api: cnb, directory, tag: plan.tag, result });
    try {
      const removed = await cleanupCnbRuntimes({ api: cnb, protectedTag: plan.tag, verifyBackup: descriptor => verifyGithubRuntime(api, descriptor) });
      console.log('CNB mirror verified; retired runtime versions: ' + removed);
    } catch { console.warn('CNB publication succeeded, but capacity cleanup needs attention. No unverified GitHub backup is deleted.'); }
  }
}
