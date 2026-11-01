import fs from 'node:fs';
import path from 'node:path';
import { manifestFor, VERSION, NODE_VERSION, TARGETS } from '../prepare-agent-runtime.mjs';
import { clientRuntimeManifest } from '../runtime-distribution.mjs';
import { fileSha256 } from './setup-harmony.mjs';

export async function validateRuntimeAssets(directory, stableTag) {
  const manifestFile = path.join(directory, 'manifest.json');
  if (!fs.lstatSync(manifestFile).isFile()) throw Error('Runtime manifest must be a regular file');
  const manifest = JSON.parse(fs.readFileSync(manifestFile, 'utf8'));
  const expected = clientRuntimeManifest(manifestFor(manifest.targets ?? []), stableTag);
  if (manifest.format !== 2 || manifest.version !== VERSION || manifest.nodeVersion !== NODE_VERSION ||
    !/^[a-f0-9]{64}$/.test(manifest.sourceSha256 ?? '') || !/^\d+\.\d+\.\d+$/.test(manifest.sdkVersion ?? '') ||
    manifest.releaseTag !== expected.releaseTag || JSON.stringify(manifest.targets) !== JSON.stringify(expected.targets) ||
    manifest.targets.map(target => target.platform).sort().join(',') !== Object.keys(TARGETS).sort().join(',')) throw Error('Invalid runtime release manifest');
  const files = [{ name: 'manifest.json', sha256: await fileSha256(manifestFile), size: fs.statSync(manifestFile).size }];
  for (const target of manifest.targets) {
    const name = target.asset.slice(7), file = path.join(directory, name);
    if (!fs.lstatSync(file).isFile() || fs.statSync(file).size !== target.size || await fileSha256(file) !== target.sha256)
      throw Error('Runtime archive checksum/size mismatch: ' + name);
    files.push({ name, sha256: target.sha256, size: target.size });
  }
  if (fs.readdirSync(directory).sort().join('\n') !== files.map(file => file.name).sort().join('\n')) throw Error('Unexpected file in runtime release payload');
  return { manifest, files };
}
export async function collectRuntimeAssets(source, output, stableTag) {
  const { manifest, files } = await validateRuntimeAssets(source);
  fs.mkdirSync(output, { recursive: true });
  for (const file of files) fs.copyFileSync(path.join(source, file.name), path.join(output, file.name), fs.constants.COPYFILE_EXCL);
  const descriptor = clientRuntimeManifest(manifest, stableTag);
  fs.writeFileSync(path.join(output, 'manifest.json'), JSON.stringify(descriptor, null, 2) + '\n');
  return descriptor;
}

/** Content-addressed preview manifests let old and new HAPs coexist during publication. */
export function publicationFiles(files, preview) {
  return files.map(file => ({ ...file, sourceName: file.sourceName ?? file.name,
    name: preview && file.name === 'manifest.json' ? `manifest-${file.sha256}.json` : file.name }));
}
