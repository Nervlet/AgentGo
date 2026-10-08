import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { resolveToolchain } from './harmony-toolchain.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const lockFile = path.join(root, 'scripts/linux-native-lock.json');
const lock = JSON.parse(fs.readFileSync(lockFile, 'utf8'));
const cache = path.join(root, '.native-deps/linux');
const output = path.join(cache, 'arm64-v8a');
const prefix = path.join(cache, 'prefix');
const sha = bytes => createHash('sha256').update(bytes).digest('hex');
const inputs = () => sha(Buffer.concat([fs.readFileSync(lockFile), fs.readFileSync(fileURLToPath(import.meta.url)),
  Buffer.from(resolveToolchain().env.OHOS_NDK_HOME)]));
const libraries = ['libqemu-system-aarch64-tci.so', 'libslirp.so.0'];
const guestManifest = path.join(root, 'entry/src/main/resources/rawfile/linux-runtime.json');
function guestDescriptor() {
  const target = asset => ({ platform: 'linux-arm64', asset, sha256: lock.guest[asset].sha256, size: lock.guest[asset].size, urls: [lock.guest[asset].url] });
  return JSON.stringify({ kernel: target('kernel_aarch64'), rootfs: target('rootfs_aarch64.qcow2') }, null, 2) + '\n';
}
function run(bin, args, cwd, env = process.env) {
  const result = spawnSync(bin, args, { cwd, env, stdio: 'inherit' });
  if (result.error || result.status !== 0) throw new Error(`Linux native build failed: ${bin} (${result.error?.message || result.status})`);
}
async function source(name, item) {
  const archive = path.join(cache, 'sources', name);
  fs.mkdirSync(path.dirname(archive), { recursive: true });
  if (!fs.existsSync(archive)) {
    const response = await fetch(item.url, { signal: AbortSignal.timeout(300000) });
    if (!response.ok) throw new Error(`Download failed: ${name} (${response.status})`);
    const bytes = Buffer.from(await response.arrayBuffer());
    if (sha(bytes) !== item.sha256) throw new Error(`Checksum mismatch: ${name}`);
    fs.writeFileSync(archive + '.pending', bytes); fs.renameSync(archive + '.pending', archive);
  }
  if (sha(fs.readFileSync(archive)) !== item.sha256) throw new Error(`Checksum mismatch: ${name}`);
  const directory = path.join(cache, name.split('.')[0]);
  const stamp = path.join(directory, '.agentgo-source');
  if (!fs.existsSync(stamp) || fs.readFileSync(stamp, 'utf8') !== item.sha256) {
    fs.rmSync(directory, { recursive: true, force: true }); fs.mkdirSync(directory);
    run('/usr/bin/tar', ['-xf', archive, '--strip-components=1', '-C', directory], cache);
    fs.writeFileSync(stamp, item.sha256);
  }
  return directory;
}
export function validateLinuxNative() {
  try {
    const manifest = JSON.parse(fs.readFileSync(path.join(output, 'manifest.json'), 'utf8'));
    return fs.readFileSync(guestManifest, 'utf8') === guestDescriptor() && manifest.inputs === inputs() && libraries.every(name => {
      const bytes = fs.readFileSync(path.join(output, name));
      return bytes[0] === 0x7f && bytes.toString('ascii', 1, 4) === 'ELF' && bytes.readUInt16LE(18) === 183 && sha(bytes) === manifest.files[name];
    });
  } catch { return false; }
}
export async function prepareLinuxNative() {
  if (process.env.OHOS_ARCH && process.env.OHOS_ARCH !== 'arm64-v8a') throw new Error('Local Linux supports arm64-v8a only');
  if (!fs.existsSync(guestManifest) || fs.readFileSync(guestManifest, 'utf8') !== guestDescriptor()) fs.writeFileSync(guestManifest, guestDescriptor());
  if (validateLinuxNative()) return;
  const sdk = resolveToolchain().env.OHOS_NDK_HOME;
  const bin = path.join(sdk, 'llvm/bin');
  const stamp = path.join(cache, 'build-inputs');
  if (!fs.existsSync(stamp) || fs.readFileSync(stamp, 'utf8') !== inputs()) {
    // These directories contain only generated native dependencies, never user workspaces.
    for (const name of ['prefix', 'qemu', 'glib', 'pcre2', 'libffi']) fs.rmSync(path.join(cache, name), { recursive: true, force: true });
  }
  fs.mkdirSync(output, { recursive: true }); fs.mkdirSync(prefix, { recursive: true });
  fs.writeFileSync(stamp, inputs());
  for (const [name, item] of Object.entries(lock.sources)) await source(name, item);
  const cc = path.join(bin, 'aarch64-unknown-linux-ohos-clang');
  const cxx = cc + '++';
  const env = { ...process.env, CC: cc, CXX: cxx, AR: path.join(bin, 'llvm-ar'), RANLIB: path.join(bin, 'llvm-ranlib'),
    STRIP: path.join(bin, 'llvm-strip'), CFLAGS: '-O2 -fPIC', CXXFLAGS: '-O2 -fPIC',
    PKG_CONFIG_PATH: '', PKG_CONFIG_LIBDIR: path.join(prefix, 'lib/pkgconfig'),
    LDFLAGS: `-L${prefix}/lib`, CMAKE_POLICY_VERSION_MINIMUM: '3.5' };
  if (!fs.existsSync(path.join(prefix, 'lib/libpcre2-8.a'))) {
    const directory = path.join(cache, 'pcre2');
    run('cmake', ['-S', '.', '-B', 'build', '-G', 'Ninja', '-DCMAKE_SYSTEM_NAME=Linux', '-DCMAKE_SYSTEM_PROCESSOR=aarch64',
      `-DCMAKE_C_COMPILER=${cc}`, `-DCMAKE_INSTALL_PREFIX=${prefix}`, '-DCMAKE_INSTALL_LIBDIR=lib', '-DCMAKE_BUILD_TYPE=Release',
      '-DCMAKE_POSITION_INDEPENDENT_CODE=ON', '-DBUILD_SHARED_LIBS=OFF', '-DPCRE2_BUILD_TESTS=OFF', '-DPCRE2_BUILD_PCRE2GREP=OFF', '-DPCRE2_SUPPORT_JIT=OFF'], directory, env);
    run('cmake', ['--build', 'build', '--parallel', '8'], directory, env);
    run('cmake', ['--install', 'build'], directory, env);
  }
  if (!fs.existsSync(path.join(prefix, 'lib/libffi.a'))) {
    const directory = path.join(cache, 'libffi');
    run('./configure', ['--host=aarch64-linux', `--prefix=${prefix}`, '--disable-shared', '--enable-static', '--disable-docs'], directory, env);
    run('make', ['-j8'], directory, env); run('make', ['install'], directory, env);
  }
  const cross = path.join(cache, 'cross.ini');
  const quoted = value => `'${value.replaceAll('\\', '\\\\').replaceAll("'", "\\'")}'`;
  fs.writeFileSync(cross, `[binaries]\nc = ${quoted(cc)}\ncpp = ${quoted(cxx)}\nar = ${quoted(env.AR)}\nstrip = ${quoted(env.STRIP)}\npkg-config = 'pkg-config'\n[host_machine]\nsystem = 'linux'\ncpu_family = 'aarch64'\ncpu = 'aarch64'\nendian = 'little'\n[properties]\nneeds_exe_wrapper = true\n[built-in options]\npkg_config_path = [${quoted(env.PKG_CONFIG_LIBDIR)}]\n`);
  if (!fs.existsSync(path.join(prefix, 'lib/libglib-2.0.a'))) {
    const directory = path.join(cache, 'glib');
    if (!fs.existsSync(path.join(directory, 'build/build.ninja'))) run('meson', ['setup', 'build', '--cross-file', cross, `--prefix=${prefix}`, '--libdir=lib',
      '-Ddefault_library=static', '-Dbuildtype=release', '-Dtests=false', '-Dinstalled_tests=false', '-Ddocumentation=false', '-Dintrospection=disabled',
      '-Dman-pages=disabled', '-Dnls=disabled', '-Dselinux=disabled', '-Dlibmount=disabled', '-Dlibelf=disabled', '-Dsysprof=disabled'], directory, env);
    run('ninja', ['-C', 'build', '-j8'], directory, env); run('meson', ['install', '-C', 'build'], directory, env);
  }
  const qemu = path.join(cache, 'qemu');
  const flags = ['-D__ARM_LSE_ATOMIC_INLINES', '-D_UAPI_LINUX_VIRTIO_VSOCK_H', '-D_UAPI_LINUX_VIRTIO_TYPES_H', '-D_UAPI_LINUX_VIRTIO_RING_H',
    '-D_UAPI_LINUX_VIRTIO_PMEM_H', '-D_UAPI_LINUX_VIRTIO_NET_H', '-D_UAPI_LINUX_VIRTIO_IOMMU_H', '-D_UAPI_LINUX_VIRTIO_FS_H',
    '-D_UAPI_LINUX_VIRTIO_CONSOLE_H', '-D_UAPI_LINUX_VIRTIO_CONFIG_H', '-D_LINUX_SYSINFO_H', '-UHAVE_OPENAT2_H', '-D__user=', '-D__force=',
    `-I${prefix}/include`, `-I${prefix}/include/glib-2.0`, `-I${prefix}/lib/glib-2.0/include`];
  const qenv = { ...env, CFLAGS: env.CFLAGS + ' ' + flags.join(' '), PKG_CONFIG: 'pkg-config' };
  if (!fs.existsSync(path.join(qemu, 'build/build.ninja'))) run('./configure', [
    '--target-list=aarch64-softmmu', '--cross-prefix=', '--host-cc=cc', '--enable-tcg', '--enable-tcg-interpreter', '--disable-kvm', '--disable-xen',
    '--disable-rust', '--disable-docs', '--disable-werror', '--disable-debug-info', '--without-default-features', '--with-coroutine=sigaltstack',
    '--enable-strip', '--enable-slirp', '--enable-virtfs', '--enable-attr', '--disable-pixman', '--disable-vnc', '--disable-tools', '--disable-guest-agent',
    '--disable-qom-cast-debug', '--disable-stack-protector', '--enable-trace-backends=nop'], qemu, qenv);
  run('ninja', ['-C', 'build', '-j8', 'libqemu-system-aarch64.so'], qemu, qenv);
  if (!/^#define CONFIG_TCG_INTERPRETER(?: 1)?$/m.test(fs.readFileSync(path.join(qemu, 'build/config-host.h'), 'utf8')))
    throw new Error('Refusing to package a QEMU build without TCI');
  fs.copyFileSync(path.join(qemu, 'build/libqemu-system-aarch64.so'), path.join(output, libraries[0]));
  fs.copyFileSync(path.join(qemu, 'build/subprojects/slirp/libslirp.so.0.4.0'), path.join(output, libraries[1]));
  for (const name of libraries) run(env.STRIP, ['--strip-unneeded', path.join(output, name)], cache, env);
  const files = Object.fromEntries(libraries.map(name => [name, sha(fs.readFileSync(path.join(output, name)))]));
  fs.writeFileSync(path.join(output, 'manifest.json'), JSON.stringify({ inputs: inputs(), qemuRevision: lock.qemuRevision, interpreter: true, files }, null, 2) + '\n');
  console.log('Local Linux TCI libraries ready');
}
if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  if (process.argv.includes('--verify-only')) {
    if (!validateLinuxNative()) throw new Error('Run node scripts/prepare-linux-native.mjs to prepare the pinned TCI backend');
  } else await prepareLinuxNative();
}
