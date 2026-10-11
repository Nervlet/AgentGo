import { createHash } from 'node:crypto';

export const GITHUB_RUNTIME_REPOSITORY = 'Nervlet/AgentGo-runtime';
export const CNB_RUNTIME_REPOSITORY = 'Nervlet.AgentGo/remote-runtime';
export const RUNTIME_DIRECTORY = '.agent-runtime-cache/releases';
export const PREVIEW_RUNTIME_TAG = 'prerelease';
export const STABLE_RUNTIME_TAG = /^v(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)$/;

/** Content identity stays independent of the preview or numbered publication tag. */
export function runtimeReleaseTag(manifest) {
  const entries = manifest.targets.map(({ platform, asset, sha256, size }) => ({ platform, asset, sha256, size }))
    .sort((a, b) => a.platform.localeCompare(b.platform));
  return 'runtime-' + createHash('sha256').update(JSON.stringify({ version: manifest.version, targets: entries })).digest('hex');
}
export function githubRuntimeUrl(tag, asset) {
  if (!(tag === PREVIEW_RUNTIME_TAG || STABLE_RUNTIME_TAG.test(tag)) || !/^remote\/[A-Za-z0-9._-]+\.tar\.gz$/.test(asset)) throw Error('Invalid runtime identity');
  return `https://github.com/${GITHUB_RUNTIME_REPOSITORY}/releases/download/${tag}/${asset.slice(7)}`;
}
export function cnbRuntimeUrl(tag, asset) {
  if (!(tag === PREVIEW_RUNTIME_TAG || STABLE_RUNTIME_TAG.test(tag)) || !/^remote\/(?:[A-Za-z0-9._-]+\.tar\.gz|manifest(?:-[a-f0-9]{64})?\.json)$/.test(asset)) throw Error('Invalid runtime identity');
  return `https://cnb.cool/${CNB_RUNTIME_REPOSITORY}/-/releases/download/${tag}/${asset.slice(7)}`;
}
export function clientRuntimeManifest(manifest, stableTag) {
  const releaseTag = runtimeReleaseTag(manifest);
  return { ...manifest, format: 2, releaseTag, targets: manifest.targets.map(target => ({ ...target,
    urls: [cnbRuntimeUrl(stableTag || PREVIEW_RUNTIME_TAG, target.asset), githubRuntimeUrl(stableTag || PREVIEW_RUNTIME_TAG, target.asset)] })) };
}
