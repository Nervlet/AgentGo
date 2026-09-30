import { createHash } from 'node:crypto';

export const GITHUB_RUNTIME_REPOSITORY = 'Nervlet/AgentGo-runtime';
export const CNB_RUNTIME_REPOSITORY = 'Nervlet.AgentGo/remote-runtime';
export const RUNTIME_DIRECTORY = '.agent-runtime-cache/releases';
export const CNB_HIGH_WATER_BYTES = 70 * 1024 ** 3;
export const CNB_LOW_WATER_BYTES = 60 * 1024 ** 3;

/** Tags identify archive bytes, not a moving branch, preview or remote protocol version. */
export function runtimeReleaseTag(manifest) {
  const entries = manifest.targets.map(({ platform, asset, sha256, size }) => ({ platform, asset, sha256, size }))
    .sort((a, b) => a.platform.localeCompare(b.platform));
  return 'runtime-' + createHash('sha256').update(JSON.stringify({ version: manifest.version, targets: entries })).digest('hex');
}
export function githubRuntimeUrl(tag, asset) {
  if (!/^runtime-[a-f0-9]{64}$/.test(tag) || !/^remote\/[A-Za-z0-9._-]+\.tar\.gz$/.test(asset)) throw Error('Invalid runtime identity');
  return `https://github.com/${GITHUB_RUNTIME_REPOSITORY}/releases/download/${tag}/${asset.slice(7)}`;
}
export function cnbRuntimeUrl(tag, asset) {
  if (!/^v(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)$/.test(tag) || !/^remote\/(?:[A-Za-z0-9._-]+\.tar\.gz|manifest\.json)$/.test(asset)) throw Error('Invalid stable runtime identity');
  return `https://cnb.cool/${CNB_RUNTIME_REPOSITORY}/-/releases/download/${tag}/${asset.slice(7)}`;
}
export function clientRuntimeManifest(manifest, stableTag) {
  const releaseTag = runtimeReleaseTag(manifest);
  return { ...manifest, format: 2, releaseTag, targets: manifest.targets.map(target => ({ ...target,
    urls: [...(stableTag ? [cnbRuntimeUrl(stableTag, target.asset)] : []), githubRuntimeUrl(releaseTag, target.asset)] })) };
}
