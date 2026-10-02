export const TASK_PET_PERMISSION = 'ohos.permission.FLOAT_VIEW';
export const TASK_PET_METADATA = 'agentgo.taskPet.enabled';

// Decoding inspects an existing signed profile; this never modifies or grants its ACLs.
export function profileAllowsTaskPet(profile, bundleName, now = Date.now()) {
  const validity = profile?.validity;
  return ['debug', 'release'].includes(profile?.type) &&
    profile['bundle-info']?.['bundle-name'] === bundleName &&
    Number.isFinite(validity?.['not-before']) && Number.isFinite(validity?.['not-after']) &&
    now >= validity['not-before'] * 1000 && now < validity['not-after'] * 1000 &&
    profile.acls?.['allowed-acls']?.includes(TASK_PET_PERMISSION) === true;
}

export function taskPetManifest(manifest, enabled) {
  const value = structuredClone(manifest), module = value.module;
  module.requestPermissions = (module.requestPermissions ?? []).filter(item => item.name !== TASK_PET_PERMISSION);
  if (enabled) module.requestPermissions.push({ name: TASK_PET_PERMISSION, reason: '$string:task_pet_permission_reason',
    usedScene: { abilities: ['EntryAbility'], when: 'inuse' } });
  module.metadata = (module.metadata ?? []).filter(item => item.name !== TASK_PET_METADATA);
  module.metadata.push({ name: TASK_PET_METADATA, value: enabled ? 'true' : 'false' });
  return value;
}
