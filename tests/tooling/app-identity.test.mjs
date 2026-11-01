import test from 'node:test';
import assert from 'node:assert/strict';
import { validateAppIdentityBuild, validateAppIdentityProduct, validateAppIdentityProvision, validateAppIdentityArtifact, appIdentityMetadata } from '../../scripts/validate-app-identity.cjs';

test('each build uses its own Huawei identity', () => {
  const stable = validateAppIdentityBuild('default', 'release');
  const dev = validateAppIdentityBuild('dev', 'debug');
  assert.notEqual(stable.config.appId, dev.config.appId);
  for (const { config, metadata } of [stable, dev]) {
    assert.equal(metadata.find(item => item.name === 'app_id').value, config.appId);
    assert.equal(metadata.find(item => item.name === 'client_id').value, config.appId);
  }
  assert.throws(() => validateAppIdentityProduct(stable.config, 'dev', 'debug'), /packageName/);
  assert.throws(() => validateAppIdentityBuild('dev', 'release'), /debug/);
  assert.deepEqual(appIdentityMetadata(dev.config, [{ name: 'other', value: 'kept' }, { name: 'app_id', value: 'old' }]),
    [{ name: 'other', value: 'kept' }, ...dev.metadata]);
});

test('signing authorization must match identity and dev signing type', () => {
  const { config } = validateAppIdentityBuild('dev', 'debug');
  const profile = { type: 'debug', 'bundle-info': { 'bundle-name': config.packageName, 'app-identifier': config.appId },
    'app-services-capabilities': {} };
  assert.doesNotThrow(() => validateAppIdentityProvision(config, profile));
  assert.throws(() => validateAppIdentityProvision(config, { ...profile, 'bundle-info': { ...profile['bundle-info'], 'app-identifier': 'wrong' } }), /match/);
  assert.throws(() => validateAppIdentityProvision(config, { ...profile, type: 'release' }), /debug/);
});

test('final HAP cannot silently package main resources into Dev or stale application identifiers', () => {
  const { config, metadata } = validateAppIdentityBuild('dev', 'debug');
  const manifest = { app: { bundleName: config.packageName, debug: true }, module: { metadata } };
  assert.doesNotThrow(() => validateAppIdentityArtifact(manifest, config, config, 'dev', 'debug'));
  const production = validateAppIdentityBuild('default', 'release').config;
  assert.throws(() => validateAppIdentityArtifact(manifest, production, config, 'dev', 'debug'));
  assert.throws(() => validateAppIdentityArtifact(manifest, { ...config, appId: 'stale' }, config, 'dev', 'debug'));
  assert.throws(() => validateAppIdentityArtifact({ ...manifest, module: { metadata: appIdentityMetadata(production) } }, config, config, 'dev', 'debug'));
});
