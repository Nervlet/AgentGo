import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { zh } from '../helpers/localization.mjs';
import { API_VERSION, PROTOCOL_VERSION } from '../../packages/remote/src/protocol.mjs';

const { AGENT_API_VERSION, requireCompatibleAgent } = loadEts('entry/src/main/ets/core/agent/AgentHandshake.ets');
const hello = { protocolVersion: PROTOCOL_VERSION, apiVersion: API_VERSION, version: '0.1.36', runtimeSha256: 'a'.repeat(64) };

test('client and remote application API declarations match independently of runtime and archive versions', () => {
  assert.equal(AGENT_API_VERSION, API_VERSION);
  for (const version of ['0.1.1', '0.1.36', '1.0.0-preview']) {
    for (const runtimeSha256 of ['a'.repeat(64), 'b'.repeat(64)]) {
      const result = { ...hello, version, runtimeSha256 }; const before = JSON.stringify(result);
      requireCompatibleAgent(result); assert.equal(JSON.stringify(result), before);
    }
  }
});

test('missing or incompatible APIs and invalid runtime identities fail closed without a release-version fallback', () => {
  for (const apiVersion of [undefined, null, 0, 2, '1', NaN]) {
    assert.throws(() => requireCompatibleAgent({ ...hello, apiVersion }), error => error.message === zh('agent_remote_api_incompatible'));
  }
  for (const patch of [{ version: '' }, { version: '../runtime' }, { version: 'x'.repeat(81) },
    { runtimeSha256: undefined }, { runtimeSha256: 'a'.repeat(63) }, { runtimeSha256: 'X'.repeat(64) }]) {
    assert.throws(() => requireCompatibleAgent({ ...hello, ...patch }), error => error.message === zh('agent_remote_identity_invalid'));
  }
  assert.throws(() => requireCompatibleAgent({ ...hello, protocolVersion: 2 }),
    error => error.message === zh('agent_incompatible_remote_protocol_151'));
});
