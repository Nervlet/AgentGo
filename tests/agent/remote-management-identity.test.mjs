import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
import { zh } from '../helpers/localization.mjs';

const digest = 'a'.repeat(64);
const host = { id: 'host', name: 'Host', hostname: 'host.example', port: 22, username: 'user', authentication: 'privateKey', credentialId: 'key' };
function harness(hello = {}, rejectApi = false) {
  const calls = [], remembered = [];
  class Channel {
    ready = Promise.resolve(); done = new Promise(() => {});
    async open() {} close() {}
  }
  class Rpc {
    close() {}
    async request(method, params) {
      calls.push(method);
      if (method === 'hello') {
        if (!params.inspect) {
          assert.equal(params.apiVersion, 1);
          if (rejectApi) throw Object.assign(new Error('API mismatch'), { code: 'CLIENT_API_MISMATCH' });
        }
        return { protocolVersion: 3, apiVersion: 1, version: '0.1.25', runtimeSha256: digest,
          capabilities: ['plugins.configure','plugins.network-proxy.revisions'], inspectionOnly: params.inspect === true, ...hello };
      }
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

test('settings and job management reuse identical and compatible newer releases without uploading or stopping them', async t => {
  for (const version of ['0.1.25', '0.1.99']) {
    const h = harness({ version, runtimeSha256: version === '0.1.25' ? digest : 'b'.repeat(64) }); t.after(() => h.remote.dispose());
    assert.equal((await h.remote.request(host, 'plugins.configure', {})).ok, true);
    assert.deepEqual(h.calls, ['hello', 'plugins.configure']);
    assert.equal(h.remembered[0].sha256, digest, 'the local bridge cache does not masquerade as the running daemon identity');
  }
});

test('management can inspect a mismatched newer API without issuing settings or maintenance mutations', async t => {
  const h = harness({ apiVersion: 2, version: '0.2.0', runtimeSha256: 'b'.repeat(64) }, true);
  t.after(() => h.remote.dispose());
  await assert.rejects(h.remote.request(host, 'plugins.configure', {}), error => error.message === zh('agent_remote_api_incompatible'));
  assert.deepEqual(h.calls, ['hello', 'hello']); assert.equal(h.remembered.length, 0);
});

test('management rejects incompatible or unidentified services before settings changes and never restarts them', async t => {
  for (const [hello, resource] of [
    [{ protocolVersion: 1 }, 'agent_incompatible_remote_protocol_151'],
    [{ apiVersion: undefined }, 'agent_remote_api_incompatible'],
    [{ apiVersion: 2 }, 'agent_remote_api_incompatible'],
    [{ runtimeSha256: undefined }, 'agent_remote_identity_invalid'],
    [{ runtimeSha256: 'invalid' }, 'agent_remote_identity_invalid'],
    [{ runtimeSha256: 'b'.repeat(64) }, 'agent_remote_build_conflict']
  ]) {
    const h = harness(hello); t.after(() => h.remote.dispose());
    await assert.rejects(h.remote.request(host, 'plugins.configure', {}), error => error.message === zh(resource));
    assert.deepEqual(h.calls, ['hello']); assert.equal(h.remembered.length, 0);
  }
});
