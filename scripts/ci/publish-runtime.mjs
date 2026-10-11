import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { validatePreparedRuntime } from '../prepare-agent-runtime.mjs';
import { validateRuntimeAssets, publicationFiles } from './runtime-assets.mjs';
import { githubApi, releaseByTag } from './publish-release.mjs';
import { currentPlan } from './release-plan.mjs';
import { publishCnbRuntime, pruneCnbPreviewRuntime, cnbApi } from './publish-cnb-runtime.mjs';
import { GITHUB_RUNTIME_REPOSITORY, CNB_RUNTIME_REPOSITORY, RUNTIME_DIRECTORY, PREVIEW_RUNTIME_TAG, STABLE_RUNTIME_TAG } from '../runtime-distribution.mjs';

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
export async function publishGithubRuntime({ api, directory, commit, stableTag }) {
  if (!/^[a-f0-9]{40}$/.test(commit ?? '')) throw Error('Runtime publication requires a commit identity');
  if (stableTag !== undefined && !STABLE_RUNTIME_TAG.test(stableTag)) throw Error('Invalid stable runtime tag');
  const { manifest, files: originalFiles } = await validateRuntimeAssets(directory, stableTag);
  const preview = stableTag === undefined, tag = stableTag || PREVIEW_RUNTIME_TAG;
  const files = publicationFiles(originalFiles, preview);
  const body = `${RUNTIME_MARKER}\nApp source/base commit: ${commit}\nRuntime identity: ${manifest.releaseTag}\nSource SHA-256: ${manifest.sourceSha256}\nProtocol version: ${manifest.version}\n`;
  let release = await releaseByTag(api, tag);
  if (release && (!release.body?.includes(RUNTIME_MARKER) || (preview && !release.prerelease))) throw Error('Runtime release is not owned by this workflow');
  if (release && !preview && release.body !== body) throw Error('Refusing to replace a different stable runtime version');
  if (!release) {
    if (await api('GET', '/git/ref/tags/' + tag)) throw Error('Runtime tag exists without a workflow-owned release');
    release = await api('POST', '/releases', { tag_name: tag, target_commitish: 'main', name: 'AgentGo Remote · ' + tag,
      body, draft: true, prerelease: preview, make_latest: 'false' });
  }
  const existing = await githubRuntimeAssets(api, release);
  if (!preview && existing.some(asset => !files.some(file => file.name === asset.name))) throw Error('Unexpected asset in immutable runtime release');
  for (const file of files) {
    const asset = existing.find(asset => asset.name === file.name);
    if (asset) checkGithubRuntimeAsset(asset, file);
    else {
      if (!preview && !release.draft) throw Error('Published runtime release is incomplete; refusing to mutate it');
      checkGithubRuntimeAsset(await api('POST', `/releases/${release.id}/assets?name=${encodeURIComponent(file.name)}`, undefined, path.join(directory, file.sourceName)), file);
    }
  }
  // Only switch the release metadata after every new file has been verified. Failures retain old assets.
  if (release.draft || preview) release = await api('PATCH', '/releases/' + release.id, { body, draft: false, prerelease: preview, make_latest: 'false' });
  if (release.draft) throw Error('Runtime release was not published');
  const uploaded = await githubRuntimeAssets(api, release);
  for (const file of files) checkGithubRuntimeAsset(uploaded.find(asset => asset.name === file.name), file);
  return { manifest, files, release };
}
export async function prunePreviewRuntime({ api, directory, commit }) {
  const { manifest, files: originalFiles } = await validateRuntimeAssets(directory);
  const files = publicationFiles(originalFiles, true);
  const release = await releaseByTag(api, PREVIEW_RUNTIME_TAG);
  if (!release || release.draft || !release.prerelease || !release.body?.includes(RUNTIME_MARKER) ||
    !release.body.includes(`App source/base commit: ${commit}\n`) || !release.body.includes(`Runtime identity: ${manifest.releaseTag}\n`))
    throw Error('Preview runtime changed; refusing to remove assets');
  const assets = await githubRuntimeAssets(api, release);
  for (const file of files) checkGithubRuntimeAsset(assets.find(asset => asset.name === file.name), file);
  const retired = assets.filter(asset => !files.some(file => file.name === asset.name));
  if (retired.some(asset => !/^(?:manifest-[a-f0-9]{64}\.json|nervlet-remote-[A-Za-z0-9._-]+-[a-f0-9]{12}\.tar\.gz)$/.test(asset.name)))
    throw Error('Unexpected asset in rolling runtime release');
  for (const asset of retired) {
    const current = await releaseByTag(api, PREVIEW_RUNTIME_TAG);
    if (current?.body !== release.body || current.id !== release.id) throw Error('Preview runtime changed during cleanup');
    await api('DELETE', '/releases/assets/' + asset.id);
  }
  return retired.length;
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const local = process.argv.length === 3 && process.argv[2] === '--local';
  const prune = process.argv.length === 3 && process.argv[2] === '--prune-preview';
  if (process.argv.length > 2 && !local && !prune) throw Error('Usage: node scripts/ci/publish-runtime.mjs [--local|--prune-preview]');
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
  // Require both credentials before changing either public channel.
  const cnb = cnbApi(CNB_RUNTIME_REPOSITORY, process.env.CNB_RELEASE_TOKEN);
  const api = githubApi(GITHUB_RUNTIME_REPOSITORY, token);
  const directory = path.resolve(local ? RUNTIME_DIRECTORY : 'runtime-assets');
  if (prune) {
    if (!plan.preview) throw Error('Only preview builds can prune rolling assets');
    const result = await validateRuntimeAssets(directory);
    console.log('Removed superseded CNB preview assets: ' + await pruneCnbPreviewRuntime({ api: cnb, result, commit: plan.sha }));
    console.log('Removed superseded GitHub preview assets: ' + await prunePreviewRuntime({ api, directory, commit: plan.sha }));
  } else {
    const result = await publishGithubRuntime({ api, directory, commit: plan.sha, stableTag: plan.preview ? undefined : plan.tag });
    console.log('Published GitHub runtime: ' + result.release.tag_name + ' / ' + result.manifest.releaseTag);
    await publishCnbRuntime({ api: cnb, directory, tag: plan.preview ? PREVIEW_RUNTIME_TAG : plan.tag, result, commit: plan.sha });
    console.log('CNB runtime published and anonymously verified: ' + (plan.preview ? PREVIEW_RUNTIME_TAG : plan.tag));
    if (local) {
      console.log('Removed superseded CNB preview assets: ' + await pruneCnbPreviewRuntime({ api: cnb, result, commit: plan.sha }));
      console.log('Removed superseded GitHub preview assets: ' + await prunePreviewRuntime({ api, directory, commit: plan.sha }));
    }
  }
}
