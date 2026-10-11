import test from 'node:test';
import assert from 'node:assert/strict';
import { validateMembershipBuild, validateMembershipProduct, validateMembershipProvision, validateMembershipArtifact, membershipMetadata } from '../../scripts/validate-membership-config.cjs';

test('each build uses its own Huawei identity and payment environment', () => {
  const stable = validateMembershipBuild('default', 'release');
  const dev = validateMembershipBuild('dev', 'debug');
  assert.equal(stable.config.enabled, true); assert.equal(dev.config.enabled, true);
  assert.equal(stable.config.sandboxOnly, false); assert.equal(dev.config.sandboxOnly, true);
  assert.notEqual(stable.config.appId, dev.config.appId);
  for (const { config, metadata } of [stable, dev]) {
    assert.equal(metadata.find(item => item.name === 'app_id').value, config.appId);
    assert.equal(metadata.find(item => item.name === 'client_id').value, config.appId);
  }
  assert.throws(() => validateMembershipProduct(stable.config, 'dev', 'debug'), /packageName/);
  assert.throws(() => validateMembershipProduct({ ...dev.config, sandboxOnly: false }, 'dev', 'debug'), /sandbox/);
  assert.throws(() => validateMembershipProduct({ ...stable.config, sandboxOnly: true }, 'default', 'debug'), /production/);
  assert.throws(() => validateMembershipBuild('dev', 'release'), /debug/);
  assert.deepEqual(membershipMetadata(dev.config, [{ name: 'other', value: 'kept' }, { name: 'app_id', value: 'old' }]),
    [{ name: 'other', value: 'kept' }, ...dev.metadata]);
});

test('signing authorization must match identity, IAP capability and sandbox signing type', () => {
  const { config } = validateMembershipBuild('dev', 'debug');
  const profile = { type: 'debug', 'bundle-info': { 'bundle-name': config.packageName, 'app-identifier': config.appId },
    'app-services-capabilities': { 'com.huawei.service.iap': {} } };
  assert.doesNotThrow(() => validateMembershipProvision(config, profile));
  assert.throws(() => validateMembershipProvision(config, { ...profile, 'bundle-info': { ...profile['bundle-info'], 'app-identifier': 'wrong' } }), /match/);
  assert.throws(() => validateMembershipProvision(config, { ...profile, 'app-services-capabilities': {} }), /IAP/);
  assert.throws(() => validateMembershipProvision(config, { ...profile, type: 'release' }), /debug/);
});

test('final HAP cannot silently package main resources into Dev or stale product identifiers', () => {
  const { config, metadata } = validateMembershipBuild('dev', 'debug');
  const manifest = { app: { bundleName: config.packageName, debug: true }, module: { metadata } };
  assert.doesNotThrow(() => validateMembershipArtifact(manifest, config, config, 'dev', 'debug'));
  const production = validateMembershipBuild('default', 'release').config;
  assert.throws(() => validateMembershipArtifact(manifest, production, config, 'dev', 'debug'));
  assert.throws(() => validateMembershipArtifact(manifest, { ...config, groupId: 'stale' }, config, 'dev', 'debug'));
  assert.throws(() => validateMembershipArtifact({ ...manifest, module: { metadata: membershipMetadata(production) } }, config, config, 'dev', 'debug'));
});
