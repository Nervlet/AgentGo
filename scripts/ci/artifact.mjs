import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { fileSha256 } from './setup-harmony.mjs';
import { resolveToolchain } from '../harmony-toolchain.mjs';
import { validateProvision } from './signing.mjs';
import { validatePreparedRuntime } from '../prepare-agent-runtime.mjs';
import { clientRuntimeManifest } from '../runtime-distribution.mjs';

export function validateManifest(manifest, plan) {
  if (manifest.app?.bundleName !== plan.bundle || manifest.module?.name !== 'entry' ||
    manifest.app.debug !== (plan.buildMode === 'debug') || manifest.app.versionName !== plan.versionName ||
    manifest.app.versionCode !== plan.versionCode) throw Error('HAP identity, mode or version differs from the release plan');
}
export async function collectArtifact(plan, root, output, verify) {
  const file = path.join(root, `entry/build/${plan.product}/outputs/${plan.product}/entry-${plan.product}-signed.hap`);
  if (!fs.statSync(file).isFile()) throw Error('Signed HAP missing');
  const result = spawnSync('/usr/bin/unzip', ['-p', file, 'module.json'], { encoding: 'utf8', maxBuffer: 2 * 1024 * 1024 });
  if (result.status !== 0) throw Error('Cannot inspect HAP metadata');
  validateManifest(JSON.parse(result.stdout), plan);
  await verify(file, plan);
  fs.mkdirSync(output, { recursive: true });
  const name = plan.assetBase + '.hap';
  const digest = await fileSha256(file), bytes = fs.statSync(file).size;
  fs.copyFileSync(file, path.join(output, name), fs.constants.COPYFILE_EXCL);
  fs.writeFileSync(path.join(output, plan.assetBase + '.sha256'), `${digest}  ${name}\n`, { flag: 'wx' });
  fs.writeFileSync(path.join(output, plan.assetBase + '.json'), JSON.stringify({ ...plan, file: name, sha256: digest, bytes, signatureVerified: true }, null, 2) + '\n', { flag: 'wx' });
  return { name, sha256: digest, bytes };
}
export function verifySignature(file, plan) {
  const { sdk } = resolveToolchain();
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-signature-'));
  try {
    const profile = path.join(directory, 'profile.p7b');
    const result = spawnSync('java', ['-jar', path.join(sdk, 'default/openharmony/toolchains/lib/hap-sign-tool.jar'),
      'verify-app', '-inFile', file, '-outCertChain', path.join(directory, 'certificate.cer'), '-outProfile', profile],
      { encoding: 'utf8', maxBuffer: 4 * 1024 * 1024, timeout: 120_000 });
    // Do not print the certificate/profile dump (debug profiles include device enrollment).
    if (result.status !== 0 || !/verify-app success/.test(result.stdout)) throw Error('Official HAP signature verification failed');
    const decoded = spawnSync('openssl', ['cms', '-verify', '-inform', 'DER', '-in', profile, '-noverify'], { encoding: 'utf8', maxBuffer: 2 * 1024 * 1024 });
    if (decoded.status !== 0) throw Error('Cannot decode the HAP embedded profile');
    validateProvision(JSON.parse(decoded.stdout), plan);
  } finally { fs.rmSync(directory, { recursive: true, force: true }); }
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  if (process.env.GITHUB_ACTIONS !== 'true' || !process.env.RUNNER_TEMP) throw Error('CI environment required');
  const plan = JSON.parse(fs.readFileSync(path.join(process.env.RUNNER_TEMP, 'agentgo-release-plan.json'), 'utf8'));
  const root = path.resolve(import.meta.dirname, '../..');
  const runtime = await validatePreparedRuntime();
  const hap = path.join(root, `entry/build/${plan.product}/outputs/${plan.product}/entry-${plan.product}-signed.hap`);
  const descriptor = spawnSync('/usr/bin/unzip', ['-p', hap, 'resources/rawfile/remote/manifest.json'], { encoding: 'utf8' });
  const entries = spawnSync('/usr/bin/unzip', ['-Z1', hap], { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 });
  const archives = (entries.stdout ?? '').split('\n').filter(name => name.startsWith('resources/rawfile/remote/') && !name.endsWith('/manifest.json'));
  if (descriptor.status !== 0 || entries.status !== 0 ||
    JSON.stringify(JSON.parse(descriptor.stdout)) !== JSON.stringify(clientRuntimeManifest(runtime)) ||
    archives.sort().join('\n') !== runtime.targets.map(target => 'resources/rawfile/' + target.asset).sort().join('\n'))
    throw Error('HAP must contain exactly the prepared remote runtime archives and their manifest');
  const result = await collectArtifact(plan, root, path.join(root, 'release-assets'), verifySignature);
  console.log(`Verified ${plan.bundle} ${plan.versionName}: ${result.name} / SHA256 ${result.sha256}`);
}
