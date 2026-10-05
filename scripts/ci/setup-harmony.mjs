import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

export function validateSdkSource(url, digest) {
  let parsed;
  try { parsed = new URL(url); } catch { throw Error('Configure HARMONY_CLT_URL with a macOS ARM64 Command Line Tools 26 archive URL'); }
  if (parsed.protocol !== 'https:' || parsed.username || parsed.password || parsed.hash || !/^[a-f0-9]{64}$/.test(digest ?? ''))
    throw Error('SDK requires an HTTPS URL without credentials and a lowercase SHA-256');
}
/** Mirrored CLT archives may be split into .aa/.ab parts; declare the .aa part and both are fetched. */
export function splitSourceUrl(url) {
  if (!url.endsWith('.aa')) return [url];
  return [url, url.slice(0, -3) + '.ab'];
}
export async function mergeArchiveParts(parts, target) {
  const handle = await fs.promises.open(target, 'w');
  try {
    for (const part of parts) {
      for await (const chunk of fs.createReadStream(part)) await handle.write(chunk);
    }
  } finally { await handle.close(); }
}
export async function fileSha256(file) {
  const hash = createHash('sha256');
  for await (const chunk of fs.createReadStream(file)) hash.update(chunk);
  return hash.digest('hex');
}
function command(bin, args) {
  const result = spawnSync(bin, args, { stdio: 'inherit' });
  if (result.error || result.status !== 0) throw Error(path.basename(bin) + ' failed');
}
export async function setupHarmony(env = process.env) {
  if (process.platform !== 'darwin' || process.arch !== 'arm64') throw Error('This workflow requires the macos-15 ARM64 runner');
  if (!env.RUNNER_TEMP || !env.GITHUB_ENV || !env.GITHUB_PATH) throw Error('GitHub runner environment required');
  validateSdkSource(env.HARMONY_CLT_URL, env.HARMONY_CLT_SHA256);
  const cache = path.join(env.RUNNER_TEMP, 'harmony-downloads');
  fs.mkdirSync(cache, { recursive: true });
  const archive = path.join(cache, 'command-line-tools.zip');
  if (!fs.existsSync(archive)) {
    const pending = archive + '.partial';
    const sources = splitSourceUrl(env.HARMONY_CLT_URL);
    const downloads = sources.map((url, index) => ({ url, file: sources.length === 1 ? pending : `${pending}.${index}` }));
    try {
      for (const download of downloads) {
        try {
          command('/usr/bin/curl', ['--fail', '--silent', '--show-error', '--location', '--retry', '3',
            '--proto', '=https', '--proto-redir', '=https', '--connect-timeout', '30', '--max-time', '1800',
            '--output', download.file, download.url]);
        } catch (error) {
          throw Error(`Failed to download Command Line Tools archive (${download.url}): ${error.message}`);
        }
      }
      if (downloads.length > 1) await mergeArchiveParts(downloads.map(download => download.file), pending);
      if (await fileSha256(pending) !== env.HARMONY_CLT_SHA256) throw Error('SDK SHA-256 mismatch');
      fs.renameSync(pending, archive);
    } finally {
      fs.rmSync(pending, { force: true });
      for (const download of downloads) if (download.file !== pending) fs.rmSync(download.file, { force: true });
    }
  }
  // Verify even a restored cache before executing anything from the archive.
  if (await fileSha256(archive) !== env.HARMONY_CLT_SHA256) throw Error('Cached SDK SHA-256 mismatch; remove the invalid Actions cache');
  const directory = path.join(env.RUNNER_TEMP, 'harmony');
  fs.mkdirSync(directory, { recursive: true });
  command('/usr/bin/ditto', ['-x', '-k', archive, directory]);
  const tools = path.join(directory, 'command-line-tools');
  for (const name of ['tool/node/bin/node', 'hvigor/bin/hvigorw.js', 'ohpm/bin/ohpm',
    'sdk/default/openharmony/native/llvm/bin/clang', 'sdk/default/hms/toolchains/lib/sdk-sign-tool-full.jar']) {
    if (!fs.existsSync(path.join(tools, name))) throw Error('Incomplete Command Line Tools archive: ' + name);
  }
  if (!fs.existsSync(path.join(tools, 'sdk/default/openharmony/ets/api/@ohos.window.floatView.d.ts')))
    throw Error('Configure HARMONY_CLT_URL and HARMONY_CLT_SHA256 for API 26 Command Line Tools');
  fs.appendFileSync(env.GITHUB_ENV, `DEVECO_CLI_CLT_PATH=${tools}\nDEVECO_SDK_HOME=${tools}/sdk\nOHOS_NDK_HOME=${tools}/sdk/default/openharmony/native\n`);
  // Keep setup-node's npm 11 on PATH for runtime packaging; Hvigor uses its bundled Node separately.
  fs.appendFileSync(env.GITHUB_PATH, path.join(tools, 'ohpm/bin') + '\n');
  command(path.join(tools, 'tool/node/bin/node'), ['--version']);
  console.log('Verified HarmonyOS Command Line Tools archive and Native SDK');
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) await setupHarmony();
