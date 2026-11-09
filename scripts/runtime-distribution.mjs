export const RUNTIME_DIRECTORY = '.agent-runtime-cache/releases';
export const RUNTIME_ARCHIVE = /^remote\/nervlet-remote-[A-Za-z0-9.-]+-[a-f0-9]{12}\.tar\.xz$/;

/** The HAP manifest only pins what the phone uploads; build provenance stays in the build cache. */
export function clientRuntimeManifest(manifest) {
  return { format: 3, version: manifest.version,
    targets: manifest.targets.map(({ platform, asset, sha256, size }) => ({ platform, asset, sha256, size })) };
}
