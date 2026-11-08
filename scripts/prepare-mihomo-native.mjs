import fs from 'node:fs';
import { prepareSubscriptionSource, subscriptionInputsHash } from './prepare-subscription-parser.mjs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const lockPath = path.join(root, 'scripts/mihomo-native-lock.json');
const lock = JSON.parse(fs.readFileSync(lockPath, 'utf8'));
const cache = path.join(root, '.native-deps/mihomo');
const arch = process.env.OHOS_ARCH || 'arm64-v8a';
const output = path.join(cache, arch);
const library = path.join(output, 'libagentgo_mihomo.so');
const manifestPath = path.join(output, 'manifest.json');
const source = path.join(cache, lock.core.directory);
const toolchain = path.join(cache, lock.go.directory);
const studio = process.env.DEVECO_STUDIO_HOME || '/Applications/DevEco-Studio.app/Contents';
const sdk = process.env.OHOS_NDK_HOME || path.join(studio, 'sdk/default/openharmony/native');
const goSource = path.join(root, 'entry/src/main/cpp/mihomo/go');
const sha = value => createHash('sha256').update(value).digest('hex');
const inputsHash = () => sha(Buffer.concat([fs.readFileSync(lockPath), fs.readFileSync(fileURLToPath(import.meta.url)),
  Buffer.from(subscriptionInputsHash()), fs.readFileSync(path.join(goSource, 'main.go')), fs.readFileSync(path.join(goSource, 'main_test.go'))]));

export function validateMihomoNative() {
  try {
    const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
    if (manifest.arch !== arch || manifest.inputs !== inputsHash() || manifest.sha256 !== sha(fs.readFileSync(library))) return false;
    const bytes = fs.readFileSync(library);
    return bytes.subarray(0, 4).equals(Buffer.from([0x7f, 0x45, 0x4c, 0x46])) && bytes[4] === 2 && bytes.readUInt16LE(18) === 183;
  } catch { return false; }
}
function command(binary, args, cwd = cache, env = process.env) {
  const result = spawnSync(binary, args, { cwd, env, stdio: 'inherit' });
  if (result.error || result.status !== 0) throw new Error(`Native proxy build failed: ${path.basename(binary)} (${result.error?.message || result.status})`);
}
async function archive(name, item) {
  const target = path.join(cache, name);
  if (!fs.existsSync(target)) {
    const response = await fetch(item.url);
    if (!response.ok) throw new Error(`Cannot download ${name}: HTTP ${response.status}`);
    const bytes = Buffer.from(await response.arrayBuffer());
    if (sha(bytes) !== item.sha256) throw new Error(`Checksum mismatch: ${name}`);
    fs.writeFileSync(target, bytes);
  }
  if (sha(fs.readFileSync(target)) !== item.sha256) throw new Error(`Checksum mismatch: ${name}`);
  if (!fs.existsSync(path.join(cache, item.directory))) command('/usr/bin/tar', ['-xzf', target, '-C', cache]);
}
export async function prepareMihomoNative() {
  if (arch !== 'arm64-v8a') throw new Error('App-only native proxy currently supports OHOS arm64-v8a only');
  if (validateMihomoNative()) return;
  const buildInputs = inputsHash();
  fs.mkdirSync(output, { recursive: true });
  await archive('go-source.tar.gz', lock.go);
  await archive('mihomo-source.tar.gz', lock.core);
  await prepareSubscriptionSource();
  const bootstrapGo = process.env.GO || '/opt/homebrew/bin/go';
  const bootstrap = spawnSync(bootstrapGo, ['env', 'GOROOT'], { encoding: 'utf8' });
  if (bootstrap.status !== 0) throw new Error('Install Go 1.26+ to bootstrap the pinned OHOS TLS-compatible toolchain');
  if (!fs.existsSync(path.join(toolchain, 'bin/go'))) {
    // Source archives have no VCS metadata; set the exact audited revision.
    fs.writeFileSync(path.join(toolchain, 'VERSION'), lock.go.version + '\n');
    command('/bin/bash', ['make.bash'], path.join(toolchain, 'src'), { ...process.env,
      GOTOOLCHAIN: 'local', GOROOT_BOOTSTRAP: bootstrap.stdout.trim(), GOCACHE: path.join(cache, 'go-cache') });
  }
  const bridge = path.join(source, 'cmd/agentgo-proxy');
  fs.mkdirSync(bridge, { recursive: true });
  for (const name of ['main.go', 'main_test.go']) fs.copyFileSync(path.join(goSource, name), path.join(bridge, name));
  const go = path.join(toolchain, 'bin/go');
  const env = { ...process.env, GOTOOLCHAIN: 'local', GOCACHE: path.join(cache, 'go-cache'),
    GOPROXY: process.env.AGENTGO_GOPROXY || 'https://proxy.golang.org', GOSUMDB: 'sum.golang.org' };
  command(go, ['mod', 'download'], source, env);
  command(go, ['test', './cmd/agentgo-proxy', '-count=1'], source, env);
  const compiler = path.join(cache, 'ohos-cc.sh');
  const quote = value => `'${value.replaceAll("'", "'\\''")}'`;
  fs.writeFileSync(compiler, `#!/bin/sh\nexec ${quote(path.join(sdk, 'llvm/bin/clang'))} --target=aarch64-linux-ohos --sysroot=${quote(path.join(sdk, 'sysroot'))} "$@"\n`, { mode: 0o755 });
  const pending = library + '.pending';
  command(go, ['build', '-trimpath', '-buildvcs=false', '-buildmode=c-shared', '-ldflags=-s -w -X main.platformTarget=ohos -extldflags=-Wl,-z,max-page-size=4096', '-o', pending, './cmd/agentgo-proxy'], source,
    { ...env, GOOS: 'linux', GOARCH: 'arm64', CGO_ENABLED: '1', CC: compiler, CGO_CFLAGS: '-fPIC', CGO_LDFLAGS: '-Wl,-soname,libagentgo_mihomo.so' });
  const readelf = spawnSync(path.join(sdk, 'llvm/bin/llvm-readelf'), ['-r', '-d', pending], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
  if (readelf.status !== 0 || !readelf.stdout.includes('R_AARCH64_TLSDESC') || readelf.stdout.includes('TEXTREL')) throw new Error('Native proxy TLS/ELF verification failed');
  if (inputsHash() !== buildInputs) throw new Error('Native proxy sources changed during compilation; run the build again');
  fs.renameSync(pending, library);
  const header = pending.replace(/\.pending$/, '.h');
  if (fs.existsSync(header)) fs.renameSync(header, path.join(output, 'libagentgo_mihomo.h'));
  fs.writeFileSync(manifestPath, JSON.stringify({ arch, inputs: buildInputs, sha256: sha(fs.readFileSync(library)), coreVersion: lock.core.version,
    coreSource: lock.core.sha256, goRevision: lock.go.revision, appOnly: true }, null, 2) + '\n');
  for (const [item, directory] of [[lock.core, source], [lock.go, toolchain]]) fs.copyFileSync(path.join(directory, 'LICENSE'), path.join(output, `${item === lock.core ? 'mihomo' : 'go'}-LICENSE`));
  console.log(`Native app proxy ready: ${arch} / Mihomo ${lock.core.version}`);
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  if (process.argv.includes('--verify-only')) {
    if (!validateMihomoNative()) throw new Error('Native Mihomo artifact missing, changed, or stale. Run scripts/prepare-mihomo-native.mjs');
    console.log('Native app proxy artifact verified');
  } else await prepareMihomoNative();
}
