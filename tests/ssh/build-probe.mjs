import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const studio = process.env.DEVECO_STUDIO_HOME || '/Applications/DevEco-Studio.app/Contents';
const cmake = process.env.CMAKE || path.join(studio, 'sdk/default/openharmony/native/build-tools/cmake/bin/cmake');
const revision = '8e181e7a8e2ded832be63d2e0749d8ff8dc26cd6';
const source = path.join(root, '.native-deps/libssh2-' + revision);
const build = path.join(root, '.ssh-test/libssh2-mac');
const openssl = process.env.NERVLET_TEST_OPENSSL || '/opt/homebrew/opt/openssl@3';
if (process.platform !== 'darwin') throw new Error('The fixture currently validates macOS /bin/sh.');
if (!fs.existsSync(source)) throw new Error('Run scripts/prepare-ssh-deps.mjs first.');
if (!fs.existsSync(path.join(openssl, 'include/openssl/crypto.h'))) throw new Error('Set NERVLET_TEST_OPENSSL to a macOS OpenSSL prefix.');
function run(command, args) {
  const result = spawnSync(command, args, { cwd: root, stdio: 'inherit' });
  if (result.status !== 0) throw new Error(command + ' failed');
}
run(cmake, ['-S', source, '-B', build, '-DCMAKE_BUILD_TYPE=Release', '-DBUILD_SHARED_LIBS=OFF',
  '-DBUILD_STATIC_LIBS=ON', '-DBUILD_EXAMPLES=OFF', '-DBUILD_TESTING=OFF', '-DCRYPTO_BACKEND=OpenSSL',
  '-DENABLE_ZLIB_COMPRESSION=OFF', '-DOPENSSL_ROOT_DIR=' + openssl]);
run(cmake, ['--build', build, '-j8']);
run('/usr/bin/clang++', ['-std=c++17', '-pthread', '-fsanitize=address,undefined', '-fno-omit-frame-pointer',
  '-Ientry/src/main/cpp', '-I' + source + '/include', '-I' + openssl + '/include',
  'tests/ssh/probe.cpp', 'entry/src/main/cpp/ssh/Session.cpp', 'entry/src/main/cpp/ssh/Download.cpp', 'entry/src/main/cpp/ssh/TextFile.cpp', 'entry/src/main/cpp/ssh/Forwarding.cpp', 'entry/src/main/cpp/ssh/WebSocketTunnel.cpp', 'entry/src/main/cpp/ssh/TunnelSocket.cpp', build + '/src/libssh2.a',
  '-L' + openssl + '/lib', '-lssl', '-lcrypto', '-o', '.ssh-test/ssh-probe-mac']);
run('/usr/bin/clang++', ['-std=c++17', '-fsanitize=address,undefined', '-fno-omit-frame-pointer',
  '-Ientry/src/main/cpp', '-I' + openssl + '/include', 'tests/ssh/key-probe.cpp', 'entry/src/main/cpp/credentials/KeyCodec.cpp',
  '-L' + openssl + '/lib', '-lcrypto', '-o', '.ssh-test/key-probe-mac']);

run('/usr/bin/clang++', ['-std=c++17', '-pthread', '-fsanitize=address,undefined', '-fno-omit-frame-pointer',
  '-Ientry/src/main/cpp', '-I' + source + '/include', '-I' + openssl + '/include',
  'tests/ssh/data-probe.cpp', 'entry/src/main/cpp/ssh/Session.cpp', 'entry/src/main/cpp/ssh/Download.cpp', 'entry/src/main/cpp/ssh/TextFile.cpp', 'entry/src/main/cpp/ssh/Forwarding.cpp', 'entry/src/main/cpp/ssh/WebSocketTunnel.cpp', 'entry/src/main/cpp/ssh/TunnelSocket.cpp', build + '/src/libssh2.a',
  '-L' + openssl + '/lib', '-lssl', '-lcrypto', '-o', '.ssh-test/ssh-data-probe-mac']);

run('/usr/bin/clang++', ['-std=c++17', '-pthread', '-fsanitize=address,undefined', '-fno-omit-frame-pointer',
  '-Ientry/src/main/cpp', '-I' + source + '/include', '-I' + openssl + '/include',
  'tests/ssh/forward-probe.cpp', 'entry/src/main/cpp/ssh/Session.cpp', 'entry/src/main/cpp/ssh/Download.cpp', 'entry/src/main/cpp/ssh/TextFile.cpp', 'entry/src/main/cpp/ssh/Forwarding.cpp', 'entry/src/main/cpp/ssh/WebSocketTunnel.cpp', 'entry/src/main/cpp/ssh/TunnelSocket.cpp', build + '/src/libssh2.a',
  '-L' + openssl + '/lib', '-lssl', '-lcrypto', '-o', '.ssh-test/ssh-forward-probe-mac']);
