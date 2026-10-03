import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const digest = 'a'.repeat(64);
const host = { id: 'host', name: 'Host', hostname: 'host.example', port: 22, username: 'user', authentication: 'privateKey', credentialId: 'key' };
function harness({ protocolVersion = 3, firstDigest = digest, busy = false } = {}) {
  const calls = [], remembered = []; let hellos = 0;
  class Channel {
    ready = Promise.resolve(); done = new Promise(() => {});
    async open() {} close() {}
  }
  class Rpc {
    close() {}
    async request(method) {
      calls.push(method);
      if (method === 'hello') return { protocolVersion, version: '0.1.25', runtimeSha256: ++hellos === 1 ? firstDigest : digest, capabilities: ['plugins.configure'] };
      if (method === 'server.shutdownIfIdle' && busy) throw Error('远端有运行中的任务，空闲后再更新');
      return { ok: true };
    }
  }
  class Bootstrap {
    async cached() { return { version: '0.1.25', sha256: digest, command: 'bridge' }; }
    remember(_host, installation) { remembered.push(installation); }
  }
  const { NetworkProxyRemote } = loadEts('entry/src/main/ets/core/network/NetworkProxyRemote.ets', {
    '../ssh/SshExecChannel': { SshExecChannel: Channel }, '../ssh/SshCore': { nativeSshDataTransport: () => ({}) },
    '../ssh/KnownHostsStore': { KnownHostsStore: class {} }, '../credentials/CredentialRuntime': { CredentialRuntime: { connections: () => ({}) } },
    '../agent/AgentRpcClient': { AgentRpcClient: Rpc }, '../agent/RemoteBootstrap': { RemoteBootstrap: Bootstrap },
    '../agent/RemoteInstallationCache': { RemoteInstallationCache: class {} }
  }, { setTimeout, clearTimeout });
  return { remote: new NetworkProxyRemote({}, () => {}), calls, remembered };
}

test('remote management replaces a same-version build before dispatching settings or job operations', async t => {
  const h = harness({ firstDigest: 'b'.repeat(64) }); t.after(() => h.remote.dispose());
  assert.equal((await h.remote.request(host, 'plugins.configure', {})).ok, true);
  assert.deepEqual(h.calls, ['hello', 'server.shutdownIfIdle', 'hello', 'plugins.configure']);
  assert.equal(h.remembered[0].sha256, digest);
});

test('remote management rejects a wrong protocol and leaves a busy old build untouched', async t => {
  for (const [options, message, calls] of [
    [{ protocolVersion: 1 }, /协议不兼容/, ['hello']],
    [{ firstDigest: 'b'.repeat(64), busy: true }, /空闲后再更新/, ['hello', 'server.shutdownIfIdle']]
  ]) {
    const h = harness(options); t.after(() => h.remote.dispose());
    await assert.rejects(h.remote.request(host, 'plugins.configure', {}), message);
    assert.deepEqual(h.calls, calls); assert.equal(h.remembered.length, 0);
  }
});
