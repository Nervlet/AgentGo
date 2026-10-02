import assert from 'node:assert/strict';
import { test } from 'node:test';
import { profileAllowsTaskPet, taskPetManifest, TASK_PET_PERMISSION, TASK_PET_METADATA } from '../../scripts/task-pet-profile.mjs';

const bundle = 'com.nervlet.agentgo';
const provision = () => ({ type: 'debug', 'bundle-info': { 'bundle-name': bundle },
  validity: { 'not-before': 10, 'not-after': 100 }, acls: { 'allowed-acls': [TASK_PET_PERMISSION] } });
test('only a matching valid signed Profile can opt in to the restricted float permission', () => {
  assert.equal(profileAllowsTaskPet(provision(), bundle, 50000), true);
  for (const profile of [undefined, {}, { ...provision(), type: 'unexpected' }, { ...provision(), acls: { 'allowed-acls': [] } },
    { ...provision(), validity: undefined }, { ...provision(), 'bundle-info': { 'bundle-name': 'other-app' } }])
    assert.equal(profileAllowsTaskPet(profile, bundle, 50000), false);
  assert.equal(profileAllowsTaskPet(provision(), bundle, 9000), false);
  assert.equal(profileAllowsTaskPet(provision(), bundle, 100000), false);
});
test('permission gating keeps unrelated manifest data and card declarations, removes unavailable ACLs and never mutates source', () => {
  const manifest = { module: { metadata: [{ name: 'client_id', value: 'public-id' }],
    requestPermissions: [{ name: 'ohos.permission.INTERNET' }, { name: TASK_PET_PERMISSION }],
    extensionAbilities: [{ name: 'TaskFormAbility', type: 'form' }], abilities: [{ name: 'EntryAbility' }] } };
  const before = structuredClone(manifest), off = taskPetManifest(manifest, false), on = taskPetManifest(off, true);
  assert.deepEqual(manifest, before); assert.deepEqual(off.module.extensionAbilities, manifest.module.extensionAbilities);
  assert.deepEqual(off.module.requestPermissions, [{ name: 'ohos.permission.INTERNET' }]);
  assert.equal(off.module.metadata.find(item => item.name === TASK_PET_METADATA).value, 'false');
  assert.equal(on.module.requestPermissions.filter(item => item.name === TASK_PET_PERMISSION).length, 1);
  assert.equal(on.module.metadata.find(item => item.name === TASK_PET_METADATA).value, 'true');
  assert.deepEqual(taskPetManifest(on, false), off);
});
