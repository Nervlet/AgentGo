import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const cache = path.join(root, '.native-deps');
const studio = process.env.DEVECO_STUDIO_HOME || '/Applications/DevEco-Studio.app/Contents';
const sdk = process.env.OHOS_NDK_HOME || path.join(studio, 'sdk/default/openharmony/native');
const arch = process.env.OHOS_ARCH || 'arm64-v8a';
if (!['arm64-v8a', 'x86_64'].includes(arch)) throw new Error('Unsupported ABI: ' + arch);
const target = arch === 'arm64-v8a' ? 'aarch64-linux-ohos' : 'x86_64-linux-ohos';
const prefix = path.join(cache, arch);
const revision = '8e181e7a8e2ded832be63d2e0749d8ff8dc26cd6';
const stamp = 'openssl-3.5.8+' + revision + '+v1';
fs.mkdirSync(cache, { recursive: true });
function command(bin, args, cwd = cache, env = process.env) {
  const r = spawnSync(bin, args, { cwd, env, stdio: 'inherit' });
  if (r.error || r.status !== 0) throw new Error(bin + ' failed: ' + (r.error?.message || r.status));
}
function download(name, url, digest) {
  const file = path.join(cache, name);
  if (!fs.existsSync(file)) command('/usr/bin/curl', ['-fLsS', '--retry', '2', url, '-o', file]);
  if (createHash('sha256').update(fs.readFileSync(file)).digest('hex') !== digest) throw new Error('Checksum mismatch: ' + name);
}
if (fs.existsSync(path.join(prefix, 'ready')) && fs.readFileSync(path.join(prefix, 'ready'), 'utf8') === stamp) process.exit(0);
download('openssl.tar.gz', 'https://github.com/openssl/openssl/releases/download/openssl-3.5.8/openssl-3.5.8.tar.gz', 'a8f84a39918ec6415ce765d9b429d313ba97b8143169c172e734b9514464f5b2');
download('libssh2.tar.gz', 'https://codeload.github.com/libssh2/libssh2/tar.gz/' + revision, '72182ea86352ce5b72bdc1031ab8e8db9e28fc647bf2dcc452b53af1a4525d07');
if (!fs.existsSync(path.join(cache, 'openssl-3.5.8'))) command('/usr/bin/tar', ['-xzf', 'openssl.tar.gz']);
if (!fs.existsSync(path.join(cache, 'libssh2-' + revision))) command('/usr/bin/tar', ['-xzf', 'libssh2.tar.gz']);
const opensslBuild = path.join(cache, 'openssl-build-' + arch);
fs.mkdirSync(opensslBuild, { recursive: true });
const env = { ...process.env, CC: path.join(sdk, 'llvm/bin/clang'), AR: path.join(sdk, 'llvm/bin/llvm-ar'),
  RANLIB: path.join(sdk, 'llvm/bin/llvm-ranlib'), CFLAGS: '--target=' + target + ' --sysroot=' + path.join(sdk, 'sysroot') + ' -fPIC',
  LDFLAGS: '--target=' + target + ' --sysroot=' + path.join(sdk, 'sysroot') };
command('/usr/bin/perl', [path.join(cache, 'openssl-3.5.8/Configure'), arch === 'arm64-v8a' ? 'linux-aarch64' : 'linux-x86_64',
  'no-shared', 'no-tests', 'no-apps', 'no-docs', 'no-module', 'no-asm', '--prefix=' + prefix, '--libdir=lib'], opensslBuild, env);
command('/usr/bin/make', ['-j8', 'build_libs'], opensslBuild, env);
command('/usr/bin/make', ['install_dev'], opensslBuild, env);
const cmake = path.join(sdk, 'build-tools/cmake/bin/cmake');
const sshBuild = path.join(cache, 'ssh-build-' + arch);
command(cmake, ['-S', path.join(cache, 'libssh2-' + revision), '-B', sshBuild,
  '-DCMAKE_TOOLCHAIN_FILE=' + path.join(sdk, 'build/cmake/ohos.toolchain.cmake'), '-DOHOS_ARCH=' + arch,
  '-DCMAKE_BUILD_TYPE=Release', '-DCMAKE_POSITION_INDEPENDENT_CODE=ON', '-DBUILD_SHARED_LIBS=OFF', '-DBUILD_STATIC_LIBS=ON',
  '-DBUILD_EXAMPLES=OFF', '-DBUILD_TESTING=OFF', '-DCRYPTO_BACKEND=OpenSSL', '-DENABLE_ZLIB_COMPRESSION=OFF',
  '-DOPENSSL_INCLUDE_DIR=' + path.join(prefix, 'include'), '-DOPENSSL_CRYPTO_LIBRARY=' + path.join(prefix, 'lib/libcrypto.a'),
  '-DOPENSSL_SSL_LIBRARY=' + path.join(prefix, 'lib/libssl.a'), '-DCMAKE_INSTALL_PREFIX=' + prefix]);
command(cmake, ['--build', sshBuild, '-j8']);
command(cmake, ['--install', sshBuild]);
fs.writeFileSync(path.join(prefix, 'ready'), stamp);
console.log('SSH native dependencies ready: ' + arch);
